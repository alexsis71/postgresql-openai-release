\set ON_ERROR_STOP on

BEGIN;
SELECT ai.register_model_profile(:'model_base_url', 'knowledge_demo', :'model_id');
UPDATE ai.model_profile SET knowledge_text = true WHERE profile = 'knowledge_demo';
COMMIT;
