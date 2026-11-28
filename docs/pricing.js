const rateFormat = new Intl.NumberFormat(undefined, {
  style: "currency",
  currency: "USD",
  minimumFractionDigits: 2,
  maximumFractionDigits: 20,
});
const tokenFormat = new Intl.NumberFormat();
const rateFields = ["input_rate", "cached_input_rate", "cache_write_short_rate", "cache_write_long_rate", "output_rate"];
let pricingRequest;

async function fetchPrices(signal) {
  const rows = [];
  for (let from = 0; ; from += PAGE_SIZE) {
    const { data, error } = await db
      .from("model_pricing")
      .select(["model", "tool", "min_prompt_tokens", ...rateFields].join(","))
      .order("model")
      .order("tool", { nullsFirst: true })
      .order("min_prompt_tokens")
      .range(from, from + PAGE_SIZE - 1)
      .abortSignal(signal);
    if (error) throw error;
    rows.push(...data);
    if (data.length < PAGE_SIZE) return rows;
  }
}

function renderPrices(rows) {
  const body = $("price-rows");
  for (const row of rows) {
    const tr = document.createElement("tr");
    const model = document.createElement("th");
    model.scope = "row";
    model.textContent = row.model;
    tr.append(model);

    const tool = row.tool == null ? "Any tool (default)" : TOOL_NAMES[row.tool] ?? row.tool;
    const threshold = Number(row.min_prompt_tokens);
    const promptSize = threshold > 0 ? `≥ ${tokenFormat.format(threshold)} tokens` : "Base";
    for (const value of [tool, promptSize]) {
      const td = document.createElement("td");
      td.textContent = value;
      tr.append(td);
    }
    for (const field of rateFields) {
      const td = document.createElement("td");
      td.className = "num";
      td.textContent = row[field] == null ? "—" : rateFormat.format(row[field]);
      tr.append(td);
    }
    body.append(tr);
  }
}

async function loadPricing() {
  pricingRequest = new AbortController();
  const { signal } = pricingRequest;
  const status = $("pricing-status");
  status.textContent = "Loading model prices…";
  try {
    const rows = await fetchPrices(signal);
    if (signal.aborted) return;
    renderPrices(rows);
    $("pricing-table").hidden = rows.length === 0;
    status.textContent = rows.length ? "" : "No model prices available.";
  } catch (error) {
    if (!signal.aborted) status.textContent = `Could not load model prices: ${error.message ?? error}`;
  }
}

function clearPricing() {
  pricingRequest?.abort();
  $("pricing-table").hidden = true;
  $("price-rows").replaceChildren();
  $("pricing-status").textContent = "";
}

bindAuth("pricing", {
  onSignedIn: loadPricing,
  onSignedOut: clearPricing,
  emailRedirectTo: new URL("./", location.href).href,
});
