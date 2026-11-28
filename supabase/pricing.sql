-- Model prices, USD per million tokens, standard tier.
-- Sources (checked 2026-10-28, Antigravity models checked 2026-11-28):
--   https://platform.claude.com/docs/en/about-claude/pricing
--   https://developers.openai.com/api/docs/pricing
--   https://ai.google.dev/gemini-api/docs/pricing
-- Fable 5.2: https://platform.claude.com/docs/en/models/fable-5-2/overview
-- Antigravity gpt-oss-120b (checked 2026-11-28; Vertex AI pay-as-you-go,
-- no cached-input discount listed):
--   https://cloud.google.com/model-garden/partner-models/pricing
--
-- Current prices apply to all history, including backfilled usage. Past price
-- changes are not tracked.
--
-- tool NULL prices a model for any tool. A row for a specific tool wins over
-- it, for models whose price depends on the tool (gpt-oss-120b: the NaviGator
-- rate for any tool, Vertex AI's for Antigravity).
--
-- Size tiers (min_prompt_tokens = all input tokens, cached or not):
--   Claude Haiku 5.5: prompts over 100,000 tokens.
--   OpenAI: prompts over 272K ("Long context: >272K input tokens").
-- Cache writes: short = Claude 5m / OpenAI 30m, long = Claude 1h / OpenAI 12h.
-- Codex does not say which cache duration it writes; its cache writes are
-- priced at the short rate.
--
-- Claude Code usage exported over OTel carries its own reported cost; these
-- Claude rows price backfilled transcripts only.
--
-- codex-auto-review is free now (it used to be billed at gpt-5.6-luna rates).
-- Antigravity Gemini 3.8 Flash uses its introductory rate (through 2026-12-31).

insert into public.model_pricing
  (model, tool, min_prompt_tokens, input_rate, cached_input_rate, cache_write_short_rate, cache_write_long_rate, output_rate)
values
  ('claude-fable-5-2',  null,        0,      8.00,  0.20, 10.00,  16.00,  40.00),
  ('claude-fable-5-1',  null,        0,     10.00,  0.25, 12.50,  20.00,  50.00),
  ('claude-fable-5',    null,        0,     10.00,  1.00, 12.50,  20.00,  50.00),
  ('claude-opus-5-5',   null,        0,      4.00,  0.20,  5.00,   8.00,  20.00),
  ('claude-opus-4-7',   null,        0,      5.00,  0.50,  6.25,  10.00,  25.00),
  ('claude-sonnet-5-5', null,        0,      2.00,  0.10,  2.50,   4.00,  10.00),
  ('claude-sonnet-5',   null,        0,      2.00,  0.20,  2.50,   4.00,  10.00),
  ('claude-haiku-5-5',  null,        0,      0.10,  0.01,  0.125,  0.20,   0.50),
  ('claude-haiku-5-5',  null,        100001, 0.50,  0.05,  0.625,  1.00,   2.50),

  ('gpt-6.2-astra',     null,        0,      8.00,  0.40, 10.00,  20.00,  40.00),
  ('gpt-6.2-astra',     null,        272001, 16.00, 0.80, 20.00,  40.00,  60.00),
  ('gpt-6.2-sol',       null,        0,      2.00,  0.10,  2.50,   5.00,  10.00),
  ('gpt-6.2-sol',       null,        272001, 4.00,  0.20,  5.00,  10.00,  15.00),
  ('gpt-6.1-sol',       null,        0,      2.00,  0.10,  2.50,   5.00,  10.00),
  ('gpt-6.1-sol',       null,        272001, 4.00,  0.20,  5.00,  10.00,  15.00),
  ('gpt-6-astra',       null,        0,     10.00,  1.00, 12.50,  25.00,  50.00),
  ('gpt-6-astra',       null,        272001, 20.00, 2.00, 25.00,  50.00,  75.00),
  ('gpt-6.1-terra',     null,        0,      1.00,  0.05,  1.25,   2.50,   5.00),
  ('gpt-6.1-terra',     null,        272001, 2.00,  0.10,  2.50,   5.00,   7.50),
  ('gpt-6-sol',         null,        0,      2.00,  0.20,  2.50,   5.00,  10.00),
  ('gpt-6-sol',         null,        272001, 4.00,  0.40,  5.00,  10.00,  15.00),
  ('gpt-6-luna',        null,        0,      0.10,  0.01,  0.125,  0.25,   0.50),
  ('gpt-6-luna',        null,        272001, 0.20,  0.02,  0.25,   0.50,   0.75),
  ('gpt-5.6-sol',       null,        0,      4.00,  0.40,  5.00,  10.00,  20.00),
  ('gpt-5.6-sol',       null,        272001, 8.00,  0.80, 10.00,  20.00,  30.00),
  ('gpt-5.6-terra',     null,        0,      2.00,  0.20,  2.50,   5.00,  12.00),
  ('gpt-5.6-terra',     null,        272001, 4.00,  0.40,  5.00,  10.00,  18.00),
  ('gpt-5.6-luna',      null,        0,      0.20,  0.02,  0.25,   0.50,   1.20),
  ('gpt-5.6-luna',      null,        272001, 0.40,  0.04,  0.50,   1.00,   1.80),
  ('codex-auto-review', null,        0,      0.00,  0.00,  0.00,   0.00,   0.00),

  ('gemini-4-hydrogen',        null,        0, 1.50, 0.075, 0.00, null,  7.50),
  ('gemini-4-neon',            null,        0, 3.00, 0.15,  0.00, null, 15.00),
  ('gemini-4-argon',           null,        0, 4.00, 0.20,  0.00, null, 20.00),
  ('gemini-4-carbon',          null,        0, 4.00, 0.20,  0.00, null, 20.00),
  ('gemini-3.8-flash',         null,        0, 0.75, 0.075, 0.00, null,  3.75),
  ('claude-sonnet-4-6',        null,        0, 3.00, 0.30,  3.75, 6.00, 15.00),
  ('claude-opus-4-6-thinking', null,        0, 5.00, 0.50,  6.25, 10.00, 25.00),
  ('gpt-oss-120b',             'antigravity', 0, 0.09, 0.09, 0.00, null,  0.36),

  ('gpt-oss-120b',                null,        0, 0.06, 0.06, 0.00, null, 0.15),
  ('meta-muse-glimmer-30b',       null,        0, 0.35, 0.35, 0.00, null, 1.50),
  ('nemotron-3-super-120b-a12b',  null,        0, 0.06, 0.06, 0.00, null, 0.24)
on conflict (model, tool, min_prompt_tokens) do update set
  input_rate = excluded.input_rate,
  cached_input_rate = excluded.cached_input_rate,
  cache_write_short_rate = excluded.cache_write_short_rate,
  cache_write_long_rate = excluded.cache_write_long_rate,
  output_rate = excluded.output_rate;
