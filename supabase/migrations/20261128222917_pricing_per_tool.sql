-- Per-tool prices: the same model can cost differently through different tools
-- (gpt-oss-120b on NaviGator vs. Antigravity). tool NULL means any tool; a
-- row for the request's tool wins over it.
--
-- Drop effective_from: every row has been dated 2000-01-01 since prices were
-- declared to apply to all history (past price changes are not tracked).

-- Recreated, not replaced: its p.* captured effective_from, and u.* now also
-- expands to query_source and effort.
drop view public.usage_with_cost;

alter table public.model_pricing drop constraint model_pricing_pkey;
alter table public.model_pricing drop column effective_from;
alter table public.model_pricing add column tool text;
alter table public.model_pricing
  add constraint model_pricing_key unique nulls not distinct (model, tool, min_prompt_tokens);

create view public.usage_with_cost
with (security_invoker = true)
as
select
  u.*,
  coalesce(u.reported_cost_usd, c.total) as estimated_cost_usd,
  c.input * c.scale as input_cost_usd,
  c.cache_read * c.scale as cache_read_cost_usd,
  c.cache_write * c.scale as cache_write_cost_usd,
  c.output * c.scale as output_cost_usd
from public.usage_events u
left join lateral (
  select mp.*
  from public.model_pricing mp
  where mp.model = u.model
    and (mp.tool = u.tool or mp.tool is null)
    and mp.min_prompt_tokens <= u.input_tokens + u.cached_input_tokens + u.cache_write_tokens
  order by mp.tool is null, mp.min_prompt_tokens desc
  limit 1
) p on true
cross join lateral (
  select
    parts.*,
    parts.input + parts.cache_read + parts.cache_write + parts.output as total,
    case
      when u.reported_cost_usd is not null and parts.input + parts.cache_read + parts.cache_write + parts.output > 0
        then u.reported_cost_usd / (parts.input + parts.cache_read + parts.cache_write + parts.output)
      else 1
    end as scale
  from (
    select
      u.input_tokens * p.input_rate / 1000000 as input,
      u.cached_input_tokens * p.cached_input_rate / 1000000 as cache_read,
      (
        coalesce(u.cache_write_5m_tokens, u.cache_write_tokens - coalesce(u.cache_write_1h_tokens, 0))
          * p.cache_write_short_rate
        + coalesce(u.cache_write_1h_tokens, 0)
          * coalesce(p.cache_write_long_rate, p.cache_write_short_rate)
      ) / 1000000 as cache_write,
      u.output_tokens * p.output_rate / 1000000 as output
  ) parts
) c;

revoke all on public.usage_with_cost from anon, authenticated;
grant select on public.usage_with_cost to authenticated;

-- The existing gpt-oss-120b price is NaviGator's; pricing.sql adds Antigravity's.
update public.model_pricing set tool = 'navigator' where model = 'gpt-oss-120b';

-- Antigravity reports the reasoning effort in every model name, not only
-- Gemini's (gpt-oss-120b-medium); move it to the effort column.
update public.usage_events
set
  effort = coalesce(effort, substring(model from '-(low|medium|high|xhigh)$')),
  model = regexp_replace(model, '-(low|medium|high|xhigh)$', '')
where tool = 'antigravity'
  and model ~ '-(low|medium|high|xhigh)$';

delete from public.model_pricing where model = 'gpt-oss-120b-medium';
