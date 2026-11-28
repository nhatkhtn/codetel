-- ChatGPT-signed-in Codex sessions use the base rate at every prompt size.
delete from public.model_pricing
where tool is null
  and min_prompt_tokens = 272001
  and model in (
    'gpt-6.2-astra', 'gpt-6.2-sol', 'gpt-6.1-sol', 'gpt-6.1-terra',
    'gpt-6-astra', 'gpt-6-sol', 'gpt-6-luna',
    'gpt-5.6-sol', 'gpt-5.6-terra', 'gpt-5.6-luna'
  );
