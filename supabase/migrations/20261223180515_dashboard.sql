-- Each RPC returns one JSON value so the API row cap never splits an
-- aggregation. Keep the original table functions available for older clients.
create function public.dashboard_usage(p_from timestamptz, p_to timestamptz, p_tz text default 'UTC')
returns jsonb language sql stable security invoker set search_path = ''
as $$
  -- Keep usage_with_cost for indexed latest-request reads. Here the full
  -- history benefits from joining non-overlapping price intervals in bulk.
  with tiers as (
    select mp.*, lead(min_prompt_tokens) over (
      partition by model, tool order by min_prompt_tokens
    ) as next_min
    from public.model_pricing mp
  ), priced as (
    select
      u.*,
      coalesce(u.reported_cost_usd, c.total) as estimated_cost_usd,
      c.input * c.scale as input_cost_usd,
      c.cache_read * c.scale as cache_read_cost_usd,
      c.cache_write * c.scale as cache_write_cost_usd,
      c.output * c.scale as output_cost_usd
    from public.usage_events u
    cross join lateral (
      select u.input_tokens + u.cached_input_tokens + u.cache_write_tokens as size
    ) prompt
    left join tiers t on t.model = u.model and t.tool = u.tool
      and prompt.size >= t.min_prompt_tokens
      and (t.next_min is null or prompt.size < t.next_min)
    left join tiers g on t.model is null and g.model = u.model and g.tool is null
      and prompt.size >= g.min_prompt_tokens
      and (g.next_min is null or prompt.size < g.next_min)
    cross join lateral (
      select
        coalesce(t.input_rate, g.input_rate) as input_rate,
        coalesce(t.cached_input_rate, g.cached_input_rate) as cached_input_rate,
        coalesce(t.cache_write_short_rate, g.cache_write_short_rate) as cache_write_short_rate,
        coalesce(t.cache_write_long_rate, g.cache_write_long_rate) as cache_write_long_rate,
        coalesce(t.output_rate, g.output_rate) as output_rate
    ) p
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
    ) c
  ), totals as (
    select
      (occurred_at at time zone p_tz)::date as day,
      extract(hour from occurred_at at time zone p_tz)::int as hour,
      tool, model,
      count(*) as requests,
      sum(input_tokens) as input_tokens,
      sum(cached_input_tokens) as cached_input_tokens,
      sum(cache_write_tokens) as cache_write_tokens,
      sum(output_tokens) as output_tokens,
      coalesce(sum(reasoning_output_tokens), 0) as reasoning_output_tokens,
      coalesce(sum(estimated_cost_usd), 0) as cost_usd,
      count(*) filter (where estimated_cost_usd is null) as unpriced_requests,
      coalesce(sum(input_cost_usd), 0) as input_cost_usd,
      coalesce(sum(cache_read_cost_usd), 0) as cache_read_cost_usd,
      coalesce(sum(cache_write_cost_usd), 0) as cache_write_cost_usd,
      coalesce(sum(output_cost_usd), 0) as output_cost_usd
    from priced
    where occurred_at >= p_from and occurred_at < p_to
    group by grouping sets ((1, 3, 4), (1, 2))
  )
  select jsonb_build_object(
    'daily', coalesce(jsonb_agg(to_jsonb(t) - 'hour' order by day, tool, model)
      filter (where hour is null), '[]'::jsonb),
    'hourly', coalesce(jsonb_agg(jsonb_build_object(
      'day', day, 'hour', hour, 'requests', requests, 'cost_usd', cost_usd,
      'tokens', input_tokens + cached_input_tokens + cache_write_tokens + output_tokens
    ) order by day, hour) filter (where hour is not null), '[]'::jsonb)
  ) from totals t;
$$;

create function public.dashboard_prompts(p_from timestamptz, p_to timestamptz, p_tz text default 'UTC')
returns jsonb language sql stable security invoker set search_path = ''
as $$
  select coalesce(jsonb_agg(p order by day, hour, tool), '[]'::jsonb)
  from public.prompt_hourly(p_from, p_to, p_tz) p;
$$;

revoke all on function public.dashboard_usage(timestamptz, timestamptz, text) from public, anon;
revoke all on function public.dashboard_prompts(timestamptz, timestamptz, text) from public, anon;
grant execute on function public.dashboard_usage(timestamptz, timestamptz, text) to authenticated;
grant execute on function public.dashboard_prompts(timestamptz, timestamptz, text) to authenticated;
