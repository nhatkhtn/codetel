-- Antigravity's "-tiered" model variants (gemini-4-hydrogen-tiered-high) are
-- the account-tier routing of the same model at the same price: fold them into
-- the base model, as ingest and backfill now do.

update public.usage_events
set model = regexp_replace(model, '-tiered$', '')
where tool = 'antigravity'
  and model ~ '^gemini-.*-tiered$';

delete from public.model_pricing
where model ~ '^gemini-.*-tiered$';
