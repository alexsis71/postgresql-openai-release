\set ON_ERROR_STOP on
GRANT USAGE ON SCHEMA ai,material TO knowledge_author,knowledge_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA material TO knowledge_author,knowledge_reader;
GRANT USAGE,CREATE ON SCHEMA draft_author TO knowledge_author;
GRANT SELECT ON ai.catalog_snapshot,ai.model_profile,ai.skill,ai.skill_binding TO knowledge_author;
GRANT SELECT ON ai.generation_draft,ai.function_generation TO knowledge_author,knowledge_reader;
GRANT INSERT ON ai.skill,ai.generation_draft,ai.function_generation,ai.llm_usage TO knowledge_author;
-- The author needs the generated ID for INSERT ... RETURNING.
GRANT SELECT (id) ON ai.llm_usage TO knowledge_author;
GRANT UPDATE (skill_fingerprint,skill_resolution,status,status_detail,generation_id,applied_at)
    ON ai.generation_draft TO knowledge_author;
GRANT USAGE ON SEQUENCE ai.generation_draft_id_seq,ai.function_generation_id_seq,ai.llm_usage_id_seq
    TO knowledge_author;
GRANT EXECUTE ON FUNCTION ai.read_artifact(uuid,integer),ai.search_knowledge(text,text,text,integer)
    TO knowledge_author,knowledge_reader;
GRANT EXECUTE ON FUNCTION ai.add_artifact(text,bytea,text,jsonb,uuid,integer),
    ai.set_artifact_access(uuid,regrole,boolean),ai.index_artifact(uuid,integer),ai.bind_artifact(uuid,text,text),
    ai.process_artifact(uuid,integer,text,integer,text),ai.draft_skill_from_artifacts(text,uuid[],integer,text),
    ai.accept_knowledge_proposals(uuid,integer[],boolean),ai.publish_skill(jsonb,integer),ai._validate_skill_draft(jsonb),
    ai._validate_unified(jsonb),ai.prepare_func(text,text,boolean),ai._make_func(text,text,boolean,boolean),
    ai.prepare_view(text,text,boolean),ai._make_view(text,text,boolean,boolean),ai.apply_draft(bigint),
    ai._get_model_profile(text),ai._complete_logged(ai.model_profile,jsonb,text),ai._request_parameters(ai.model_profile),
    ai._skill_context(text[]),ai._unified_policy(text,text,boolean),ai._unified_subject(text,jsonb),
    ai._unified_preflight(jsonb,text,jsonb),ai._filter_catalog_extensions(jsonb,jsonb),
    ai._select_function_catalog(jsonb,text,jsonb),ai._normalize_select_body(text),ai._validate_report_contract(jsonb),
    ai._review_function(jsonb,text),ai._collect_catalog(text),ai.describe_contract(text),ai.explain_generation(text),
    ai.export_draft(bigint),ai.formalize_skill(jsonb,text,text,text,text[],text[],jsonb,text)
    TO knowledge_author;
