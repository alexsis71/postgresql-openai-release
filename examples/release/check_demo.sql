\set ON_ERROR_STOP on
BEGIN;

DO $check$
DECLARE
    p ai.model_profile;
BEGIN
    p.request_options := '{"chat_template_kwargs":{"enable_thinking":true}}';
    IF ai._request_parameters(p) #>> '{chat_template_kwargs,enable_thinking}' IS DISTINCT FROM 'true' THEN
        RAISE EXCEPTION 'Profile thinking option was not preserved';
    END IF;
    PERFORM set_config('ai.enable_thinking','off',true);
    IF ai._request_parameters(p) #>> '{chat_template_kwargs,enable_thinking}' IS DISTINCT FROM 'false' THEN
        RAISE EXCEPTION 'Session thinking option did not override the profile';
    END IF;
    PERFORM set_config('ai.enable_thinking','',true);
    p.request_options := '{"chat_template_kwargs":{"reasoning_effort":"no_think"}}';
    IF ai._request_parameters(p) #> '{chat_template_kwargs}' IS DISTINCT FROM
        '{"reasoning_effort":"no_think","enable_thinking":false}'::jsonb THEN
        RAISE EXCEPTION 'The existing Hy4 Flash options changed';
    END IF;
END
$check$;

SELECT ai.register_model_profile('https://models.example.invalid/v1/', 'release-check', 'first-model');
UPDATE ai.model_profile SET max_tokens = 3072, knowledge_text = true WHERE profile = 'release-check';
SELECT ai.register_model_profile('https://other.example.invalid/v1', 'release-check', 'second-model');

DO $check$
BEGIN
    IF NOT EXISTS (SELECT FROM ai.model_profile WHERE profile = 'release-check'
                   AND endpoint = 'https://other.example.invalid/v1/chat/completions'
                   AND model = 'second-model' AND max_tokens = 3072 AND knowledge_text)
       OR has_function_privilege('knowledge_author','ai.register_model_profile(text,text,text)','EXECUTE')
       OR to_regprocedure('ai.register_model_profile(text,text)') IS NULL THEN
        RAISE EXCEPTION 'Profile registration, compatibility, or permissions check failed';
    END IF;
END
$check$;

SET LOCAL ROLE knowledge_author;
SELECT ai.import_artifact_text('demo-check','release-check.md',
    convert_to('Складской приход склада учитывает поступления материала в килограммах.','UTF8'),
    'material', '', false, true);

DO $check$
BEGIN
    IF NOT EXISTS (
           SELECT FROM ai.skill_binding b JOIN ai.skill s
             ON (s.name, s.version) = (b.skill_name, b.skill_version)
           WHERE b.target_schema = 'draft_author' AND b.target_function = 'warehouse_receipts'
             AND b.skill_name = 'material-receipts' AND b.skill_version = 1
             AND s.unified->>'object_kind' = 'function')
       OR (SELECT count(*) FROM ai.catalog_snapshot WHERE schema_name='material') <> 1
       OR (SELECT sum(quantity) FROM material.operation
           WHERE warehouse_id=1 AND operation_type='receipt' AND status='posted'
             AND operation_date >= DATE '2026-03-01' AND operation_date < DATE '2026-04-01') IS DISTINCT FROM 22::numeric
       OR NOT EXISTS (SELECT FROM ai.search_knowledge('поступления материала','user','material',5)) THEN
        RAISE EXCEPTION 'Demo Skill binding, catalog, seed data, or User RAG check failed';
    END IF;
END
$check$;

ROLLBACK;
