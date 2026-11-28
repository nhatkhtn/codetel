-- The NaviGator gpt-oss-120b price also covers Codex's gpt-oss-120b usage, so it
-- is the any-tool row; Antigravity keeps its own row.
update public.model_pricing
set tool = null
where model = 'gpt-oss-120b' and tool = 'navigator';
