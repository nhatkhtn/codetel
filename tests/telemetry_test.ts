import { assert, assertEquals } from "jsr:@std/assert@1";
import {
  attrs,
  backfillError,
  DROPPED_LOG_EVENTS,
  isDroppedLog,
  type Parsed,
  parseLogs,
  parseTraces,
  promptBackfillError,
  type UsageEvent,
} from "../supabase/functions/_shared/telemetry.ts";

interface Upload {
  path: string;
  body: unknown;
}

function fixture(name: string): Upload[] {
  return JSON.parse(Deno.readTextFileSync(new URL(`./fixtures/${name}.json`, import.meta.url)));
}

async function parseAll(uploads: Upload[]): Promise<Parsed> {
  const out: Parsed = { records: [], usage: [], prompts: [] };
  for (const u of uploads) {
    const p = u.path === "/v1/logs" ? await parseLogs(u.body) : parseTraces(u.body);
    out.records.push(...p.records);
    out.usage.push(...p.usage);
    out.prompts.push(...p.prompts);
  }
  return out;
}

// deno-lint-ignore no-explicit-any
function turnTotals(parsed: Parsed): Record<string, any>[] {
  // deno-lint-ignore no-explicit-any
  return parsed.records.filter((r) => r.name === "session_task.turn").map((r: any) => attrs(r.payload.span.attributes));
}

function sum(rows: UsageEvent[], key: keyof UsageEvent): number {
  return rows.reduce((s, r) => s + Number(r[key] ?? 0), 0);
}

Deno.test("codex: per-request usage excludes warmup and matches the turn span", async () => {
  for (const name of ["codex_new_session", "codex_resumed_session"]) {
    const parsed = await parseAll(fixture(name));
    const [turn] = turnTotals(parsed);
    assert(turn, `${name}: turn span kept`);
    const u = parsed.usage;
    assertEquals(sum(u, "input_tokens") + sum(u, "cached_input_tokens") + sum(u, "cache_write_tokens"),
      turn["codex.turn.token_usage.input_tokens"], `${name}: input`);
    assertEquals(sum(u, "cached_input_tokens"), turn["codex.turn.token_usage.cached_input_tokens"], `${name}: cached`);
    assertEquals(sum(u, "input_tokens"), turn["codex.turn.token_usage.non_cached_input_tokens"], `${name}: uncached`);
    assertEquals(sum(u, "output_tokens"), turn["codex.turn.token_usage.output_tokens"], `${name}: output`);
    assertEquals(sum(u, "reasoning_output_tokens"), turn["codex.turn.token_usage.reasoning_output_tokens"], `${name}: reasoning`);
    for (const row of u) {
      assertEquals(row.tool, "codex");
      assert(row.id.startsWith("codex:"));
    }
  }
});

Deno.test("codex: request counts per fixture", async () => {
  assertEquals((await parseAll(fixture("codex_new_session"))).usage.length, 3);
  assertEquals((await parseAll(fixture("codex_resumed_session"))).usage.length, 1);
});

for (const name of ["claude_session", "codex_new_session"]) {
  Deno.test(`${name}: tool decision and result logs are not stored, other logs are`, async () => {
    const uploads = fixture(name);
    const parsed = await parseAll(uploads);
    assert(!parsed.records.some((r) => DROPPED_LOG_EVENTS.has(r.name)));
    assert(!parsed.records.some((r) => r.name === "codex.sse_event" && attrs(r.payload.record.attributes)["event.kind"] !== "response.completed"));
    let logs = 0, dropped = 0;
    for (const u of uploads.filter((u) => u.path === "/v1/logs")) {
      // deno-lint-ignore no-explicit-any
      for (const rl of (u.body as any).resourceLogs) {
        for (const sl of rl.scopeLogs) {
          for (const lr of sl.logRecords) {
            logs++;
            if (isDroppedLog(String(attrs(lr.attributes)["event.name"]), attrs(lr.attributes))) dropped++;
          }
        }
      }
    }
    assert(dropped > 0, "fixture contains tool events");
    assertEquals(parsed.records.filter((r) => r.id.startsWith("log:")).length, logs - dropped);
  });
}

Deno.test("claude: MCP connection and plugin load logs are dropped", () => {
  for (const name of ["mcp_server_connection", "plugin_loaded"]) assert(isDroppedLog(name, {}), name);
  assert(!isDroppedLog("api_request", {}));
});

Deno.test("traces: only session_task.turn spans are stored", async () => {
  const parsed = await parseAll(fixture("codex_new_session"));
  const spans = parsed.records.filter((r) => r.id.startsWith("span:"));
  assertEquals(spans.map((r) => r.name), ["session_task.turn"]);
});

Deno.test("ids are stable when a batch is parsed again", async () => {
  for (const name of ["codex_new_session", "claude_session", "antigravity_session"]) {
    const a = await parseAll(fixture(name));
    const b = await parseAll(fixture(name));
    assertEquals(a.records.map((r) => r.id), b.records.map((r) => r.id));
    assertEquals(a.usage.map((r) => r.id), b.usage.map((r) => r.id));
    assertEquals(new Set(a.records.map((r) => r.id)).size, a.records.length, `${name}: record ids unique`);
  }
});

Deno.test("claude: api_request logs become usage rows with reported cost", async () => {
  const parsed = await parseAll(fixture("claude_session"));
  assertEquals(parsed.usage.length, 2);
  for (const row of parsed.usage) {
    assertEquals(row.tool, "claude_code");
    assertEquals(row.id, row.request_id);
    assert(row.turn_id);
    assert(row.reported_cost_usd != null && row.reported_cost_usd > 0);
    assertEquals(row.cache_write_tokens, (row.cache_write_5m_tokens ?? 0) + (row.cache_write_1h_tokens ?? 0));
  }
  assertEquals(parsed.usage.map((r) => [r.input_tokens, r.output_tokens, r.cached_input_tokens, r.cache_write_tokens]), [
    [2, 78, 2136, 1719],
    [2, 4, 3855, 88],
  ]);
  assertEquals(parsed.usage.map((r) => r.reported_cost_usd), [0.0157472, 0.001563]);
});

Deno.test("claude: user_prompt logs become prompt rows keyed by prompt ID", async () => {
  const parsed = await parseAll(fixture("claude_session"));
  assertEquals(parsed.prompts, [{
    id: "00000000-0000-4000-8000-000000000009",
    occurred_at: "2026-10-28T16:08:14.669Z",
    tool: "claude_code",
    session_id: "00000000-0000-4000-8000-000000000008",
    prompt_length: 143,
    command_name: null,
    originator: null,
  }]);
  // The fixture was recorded with claude -p.
  for (const row of parsed.usage) assertEquals(row.query_source, "sdk");
});

Deno.test("codex: user_prompt logs become prompt rows with the originator", async () => {
  const a = await parseAll(fixture("codex_new_session"));
  assertEquals(a.prompts.map((p) => [p.tool, p.session_id, p.prompt_length, p.originator, p.command_name]), [
    ["codex", "00000000-0000-4000-8000-000000000001", 174, "codex_exec", null],
  ]);
  assert(a.prompts[0].id.startsWith("codex:"));
  const again = await parseAll(fixture("codex_new_session"));
  assertEquals(again.prompts[0].id, a.prompts[0].id);
  const resumed = await parseAll(fixture("codex_resumed_session"));
  assertEquals(resumed.prompts.map((p) => p.prompt_length), [73]);
  assert(resumed.prompts[0].id !== a.prompts[0].id);
});

Deno.test("backfill rows are validated", () => {
  const ok = {
    id: "resp_1",
    occurred_at: "2026-10-01T00:00:00Z",
    tool: "codex",
    model: "gpt-6.1-sol",
    session_id: "s",
    turn_id: "t",
    request_id: "resp_1",
    input_tokens: 1,
    cached_input_tokens: 0,
    cache_write_tokens: 0,
    cache_write_5m_tokens: null,
    cache_write_1h_tokens: null,
    output_tokens: 1,
    reasoning_output_tokens: 0,
    reported_cost_usd: null,
  };
  assertEquals(backfillError(ok), null);
  assertEquals(backfillError({ ...ok, tool: "antigravity" }), null);
  assert(backfillError({ ...ok, tool: "other" }));
  assert(backfillError({ ...ok, input_tokens: -1 }));
  assert(backfillError({ ...ok, output_tokens: 1.5 }));
  assert(backfillError({ ...ok, occurred_at: "yesterday" }));
  assert(backfillError({ ...ok, reported_cost_usd: 1 }));
  assert(backfillError({ ...ok, id: "" }));
  assertEquals(backfillError({ ...ok, query_source: "sdk" }), null);
  assert(backfillError({ ...ok, query_source: 1 }));
  assertEquals(backfillError({ ...ok, effort: "high" }), null);
  assertEquals(backfillError({ ...ok, effort: null }), null);
  assert(backfillError({ ...ok, effort: 1 }));
});

Deno.test("backfill prompt rows are validated", () => {
  const ok = {
    id: "p1",
    occurred_at: "2026-10-01T00:00:00Z",
    tool: "claude_code",
    session_id: "s",
    prompt_length: 12,
    command_name: null,
    originator: null,
  };
  assertEquals(promptBackfillError(ok), null);
  assertEquals(promptBackfillError({ ...ok, tool: "antigravity" }), null);
  assertEquals(promptBackfillError({ ...ok, command_name: "compact" }), null);
  assert(promptBackfillError({ ...ok, tool: "other" }));
  assert(promptBackfillError({ ...ok, prompt_length: -1 }));
  assert(promptBackfillError({ ...ok, prompt_length: "12" }));
  assert(promptBackfillError({ ...ok, session_id: "" }));
  assert(promptBackfillError({ ...ok, originator: 3 }));
});

Deno.test("raw records drop identity, constant resource attributes and scope; usage is unchanged", async () => {
  const dropped = ["user.email", "user.id", "user.account_id", "user.account_uuid", "organization.id"];
  const droppedResource = ["telemetry.sdk.name", "telemetry.sdk.version", "telemetry.sdk.language", "os.type", "os.version", "host.arch", "env"];
  for (const name of ["codex_new_session", "codex_resumed_session"]) {
    const parsed = await parseAll(fixture(name));
    assert(parsed.records.length > 0 && parsed.usage.length > 0);
    for (const r of parsed.records) {
      // deno-lint-ignore no-explicit-any
      const p = r.payload as any;
      const item = p.record ?? p.span;
      const recordKeys = (item.attributes ?? []).map((a: { key: string }) => a.key);
      const resourceKeys = (p.resource?.attributes ?? []).map((a: { key: string }) => a.key);
      for (const k of dropped) assert(!recordKeys.includes(k), `${name}: ${r.name} keeps ${k}`);
      for (const k of droppedResource) assert(!resourceKeys.includes(k), `${name}: ${r.name} keeps resource ${k}`);
      assert(!("scope" in p), `${name}: ${r.name} keeps scope`);
      assert(resourceKeys.includes("service.name"), `${name}: ${r.name} lost service.name`);
    }
  }
});

Deno.test("antigravity: api_request and user_prompt logs become usage and prompt rows", async () => {
  const parsed = await parseAll(fixture("antigravity_session"));
  assertEquals(parsed.records.length, 3);
  assertEquals(parsed.usage.map((r) => [r.id, r.tool, r.model, r.effort, r.input_tokens, r.cached_input_tokens, r.cache_write_tokens, r.output_tokens]), [
    ["agy:00000000-0000-4000-8000-000000000010:1", "antigravity", "gemini-4-hydrogen", "high", 10927, 0, 0, 535],
    ["agy:00000000-0000-4000-8000-000000000010:4", "antigravity", "gemini-4-hydrogen", "high", 3627, 10928, 0, 291],
  ]);
  assertEquals(parsed.prompts, [{
    id: "agy:00000000-0000-4000-8000-000000000010:0",
    occurred_at: "2026-11-25T21:19:50Z",
    tool: "antigravity",
    session_id: "00000000-0000-4000-8000-000000000010",
    prompt_length: 42,
    command_name: null,
    originator: "antigravity-cli",
  }]);

  const str = (key: string, v: string) => ({ key, value: { stringValue: v } });
  const int = (key: string, v: number) => ({ key, value: { intValue: String(v) } });
  const step = (index: number, model: string) => ({
    body: { stringValue: "antigravity.api_request" },
    attributes: [
      str("event.name", "antigravity.api_request"),
      str("event.timestamp", "2026-11-28T00:00:00Z"),
      str("conversation.id", "s-models"),
      int("step.index", index),
      str("model", model),
      int("input_tokens", 10),
      int("output_tokens", 5),
    ],
  });
  const models = await parseLogs({
    resourceLogs: [{
      resource: { attributes: [str("service.name", "antigravity-cli")] },
      scopeLogs: [{
        logRecords: [
          step(1, "gpt-oss-120b-medium"),
          step(2, "gemini-4-hydrogen-tiered-xhigh"),
          step(3, "gemini-4-hydrogen-tiered"),
          step(4, "gemini-4-neon"),
        ],
      }],
    }],
  });
  assertEquals(models.usage.map((r) => [r.model, r.effort]), [
    ["gpt-oss-120b-medium", null],
    ["gemini-4-hydrogen", "xhigh"],
    ["gemini-4-hydrogen", null],
    ["gemini-4-neon", null],
  ]);
});

Deno.test("navigator: api_request from the credential proxy becomes a usage row", async () => {
  const str = (key: string, v: string) => ({ key, value: { stringValue: v } });
  const int = (key: string, v: number) => ({ key, value: { intValue: String(v) } });
  const body = {
    resourceLogs: [{
      resource: { attributes: [str("service.name", "navigator-proxy")] },
      scopeLogs: [{
        scope: { name: "codetel.navigator_proxy" },
        logRecords: [{
          timeUnixNano: "1795000000000000000",
          body: { stringValue: "navigator.api_request" },
          attributes: [
            str("event.name", "navigator.api_request"),
            str("event.timestamp", "2026-11-26T12:00:00.000Z"),
            str("request_id", "navigator:abc"),
            str("session.id", "navigator:host1"),
            str("model", "gpt-oss-120b"),
            int("input_tokens", 100),
            int("cached_input_tokens", 0),
            int("output_tokens", 20),
            int("reasoning_output_tokens", 5),
          ],
        }],
      }],
    }],
  };
  const parsed = await parseLogs(body);
  assertEquals(parsed.usage.length, 1);
  const u = parsed.usage[0];
  assertEquals(
    [u.id, u.tool, u.model, u.session_id, u.input_tokens, u.cache_write_tokens, u.output_tokens, u.reasoning_output_tokens],
    ["navigator:abc", "navigator", "gpt-oss-120b", "navigator:host1", 100, 0, 20, 5],
  );
  assertEquals(backfillError({ ...u }), null);
});
