\set ON_ERROR_STOP on
-- Run as the administrator of the shared synthetic demo.
GRANT SELECT, INSERT ON ai.conversation TO knowledge_author;
GRANT UPDATE (turn_count,updated_at) ON ai.conversation TO knowledge_author;
GRANT SELECT, INSERT ON ai.message TO knowledge_author;
GRANT SELECT (id,draft), INSERT (draft) ON ai.interactive_skill_draft TO knowledge_author;
GRANT SELECT ON ai.skill_verification TO knowledge_author;
GRANT EXECUTE ON FUNCTION ai.create_conversation(text),ai.list_conversations(),
    ai.llm(text,text,text,jsonb,text[]),ai.llm_with_context(text,text,text,jsonb,text[]),
    ai.chat(uuid,text,text,text,text[]),ai.draft_skill(uuid,text,text,text),
    ai.make_func(text,text),ai.make_view(text,text),ai.review_function(regprocedure,text,text),
    ai.optimize_query(text,text,text),ai.optimize_query_with_context(text,text,text,regprocedure),
    ai.optimize_query_text(text,text,text,regprocedure),
    ai.prepare_func_text(text,text,boolean),ai.prepare_view_text(text,text,boolean),
    ai.make_func_text(text,text),ai.make_view_text(text,text),ai.review_function_text(regprocedure,text,text),
    ai.apply_draft_text(bigint),ai.check_draft_text(bigint),ai.chat_text(uuid,text,text,text,text[]),
    ai.draft_skill_text(uuid,text,text,text),ai.publish_skill_text(uuid,integer),
    ai.add_artifact_text(text,bytea,text,jsonb,uuid,integer),ai.process_artifact_text(uuid,integer,text,integer,text),
    ai.draft_skill_from_artifacts_text(text,uuid[],integer,text),
    ai.publish_knowledge_skill_text(uuid,integer[],integer,boolean),
    ai.confirm_knowledge_skill_text(uuid,integer[],integer,boolean) TO knowledge_author;
