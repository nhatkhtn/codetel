-- Separate Antigravity reasoning effort from model name so model_pricing
-- holds one row per base model irrespective of effort.

alter table public.usage_events
  add column if not exists effort text;

update public.usage_events
set
  effort = coalesce(effort, substring(model from '-(low|medium|high|xhigh)$')),
  model = regexp_replace(model, '-(low|medium|high|xhigh)$', '')
where tool = 'antigravity'
  and model ~ '^gemini-.*-(low|medium|high|xhigh)$';

delete from public.model_pricing
where model ~ '^gemini-.*-(low|medium|high|xhigh)$';

drop function private.ingest(jsonb, jsonb, jsonb);

create function private.ingest(p_records jsonb, p_usage jsonb, p_prompts jsonb default '[]'::jsonb)
returns table (records_inserted bigint, usage_inserted bigint, prompts_inserted bigint)
language sql
set search_path = ''
as $$
  with r as (
    insert into public.telemetry_records (id, occurred_at, name, payload)
    select t.id, t.occurred_at, t.name, t.payload
    from jsonb_to_recordset(coalesce(p_records, '[]'::jsonb))
      as t (id text, occurred_at timestamptz, name text, payload jsonb)
    on conflict (id) do nothing
    returning 1
  ),
  u as (
    insert into public.usage_events (
      id, occurred_at, tool, model, effort, session_id, turn_id, request_id,
      input_tokens, cached_input_tokens, cache_write_tokens,
      cache_write_5m_tokens, cache_write_1h_tokens,
      output_tokens, reasoning_output_tokens, reported_cost_usd, query_source
    )
    select
      t.id, t.occurred_at, t.tool, t.model, t.effort, t.session_id, t.turn_id, t.request_id,
      t.input_tokens, t.cached_input_tokens, t.cache_write_tokens,
      t.cache_write_5m_tokens, t.cache_write_1h_tokens,
      t.output_tokens, t.reasoning_output_tokens, t.reported_cost_usd, t.query_source
    from jsonb_to_recordset(coalesce(p_usage, '[]'::jsonb))
      as t (
        id text, occurred_at timestamptz, tool text, model text, effort text, session_id text,
        turn_id text, request_id text,
        input_tokens bigint, cached_input_tokens bigint, cache_write_tokens bigint,
        cache_write_5m_tokens bigint, cache_write_1h_tokens bigint,
        output_tokens bigint, reasoning_output_tokens bigint, reported_cost_usd numeric,
        query_source text
      )
    on conflict (id) do update set
      query_source = coalesce(public.usage_events.query_source, excluded.query_source),
      effort = coalesce(public.usage_events.effort, excluded.effort)
      where (public.usage_events.query_source is null and excluded.query_source is not null)
         or (public.usage_events.effort is null and excluded.effort is not null)
    returning (xmax = 0) as inserted
  ),
  p as (
    insert into public.prompt_events (id, occurred_at, tool, session_id, prompt_length, command_name, originator)
    select t.id, t.occurred_at, t.tool, t.session_id, t.prompt_length, t.command_name, t.originator
    from jsonb_to_recordset(coalesce(p_prompts, '[]'::jsonb))
      as t (
        id text, occurred_at timestamptz, tool text, session_id text,
        prompt_length integer, command_name text, originator text
      )
    on conflict (id) do nothing
    returning 1
  )
  select (select count(*) from r), (select count(*) from u where inserted), (select count(*) from p);
$$;

revoke all on function private.ingest(jsonb, jsonb, jsonb) from public, anon, authenticated;
