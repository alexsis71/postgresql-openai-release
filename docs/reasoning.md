# Reasoning by model profile

[Русская версия](ru/reasoning.md)

Starting with `postgresql_openai` 0.4.7, reasoning controls take the name from
`ai.model_profile.profile`. The provider receives the model name from
`ai.model_profile.model`. Each profile can map modes to the options accepted by
its endpoint.

## Configure a profile

An administrator sets `ai.model_profile.reasoning_modes`. Available mode names
are `off`, `on`, `minimal`, `low`, `medium`, `high`, `xhigh`, and `max`.
Each entry maps a mode to one native request field. Supported paths are
`chat_template_kwargs.enable_thinking` (boolean),
`chat_template_kwargs.reasoning_effort`, and `reasoning_effort` (nonempty string).
Configure the modes accepted by the specific endpoint.

```sql
UPDATE ai.model_profile
SET reasoning_modes = '{
  "off": {"chat_template_kwargs": {"enable_thinking": false}},
  "on":  {"chat_template_kwargs": {"enable_thinking": true}}
}'::jsonb
WHERE profile = 'qwen_local';

UPDATE ai.model_profile
SET reasoning_modes = '{
  "off":  {"chat_template_kwargs": {"reasoning_effort": "no_think"}},
  "on":   {"chat_template_kwargs": {"reasoning_effort": "high"}},
  "high": {"chat_template_kwargs": {"reasoning_effort": "high"}}
}'::jsonb
WHERE profile = 'hy4_local';

SELECT ai.set_model_profile_reasoning('hy4_local', 'on');
```

Use an explicit transaction for a temporary override. `ai.set_reasoning`
requires SELECT on the `profile` and `reasoning_modes` columns and works in
read-only transactions. Structured Query operations that must record a journal
entry require a read-write transaction.

```sql
BEGIN READ ONLY;
SELECT ai.set_reasoning('hy4_local', 'off');
SELECT answer FROM ai.llm('Answer concisely', 'What is 19 × 23?', 'hy4_local');
COMMIT;
```

An override applies only to the named profile and expires on COMMIT or ROLLBACK.
`ai.set_reasoning('hy4_local', 'default')` clears the override.
`ai.set_model_profile_reasoning('hy4_local', 'default')` clears the saved mode
and requires UPDATE on `reasoning_mode` and SELECT on `profile` and
`reasoning_modes`.

When a mode is selected, the request builder replaces the reasoning fields
with the mapped option and preserves unrelated options such as `temperature`
and other `chat_template_kwargs` keys. A mapped profile with no selected mode
uses the original `request_options`. Unmapped profiles retain their legacy
behavior, including the `ai.enable_thinking` and `ai.reasoning_effort` settings.
An unsupported mode or malformed mapping raises SQLSTATE `22023` before an
HTTP request. The endpoint determines which native values it accepts.

Install the SQL package and run
`ALTER EXTENSION postgresql_openai UPDATE TO '0.4.7';` to upgrade. Existing
profiles retain their settings. The release uses ai_fdw 0.2.0.
