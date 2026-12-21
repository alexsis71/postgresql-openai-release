\set ON_ERROR_STOP on
-- Run as database administrator after an independently verified backup.
-- Keep these restricted snapshots OUTSIDE the extension and its dump list.
BEGIN;
SET LOCAL search_path=pg_catalog,pg_temp;
SET LOCAL row_security=off;
DO $$
BEGIN
 IF (SELECT extversion FROM pg_extension WHERE extname='postgresql_openai') IS DISTINCT FROM '0.4.7'
 THEN RAISE EXCEPTION 'Expected postgresql_openai 0.4.7'; END IF;
END $$;
LOCK TABLE ai.skill,ai.skill_binding,ai.generation_draft,ai.function_generation,
    ai.skill_verification,ai.knowledge_proposal,ai.interactive_skill_draft IN ACCESS EXCLUSIVE MODE;
CREATE SCHEMA us047_archive;
REVOKE ALL ON SCHEMA us047_archive FROM PUBLIC;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['skill','skill_binding','generation_draft','function_generation',
                          'skill_verification','knowledge_proposal','interactive_skill_draft'] LOOP
    EXECUTE format('CREATE TABLE us047_archive.%I AS TABLE ai.%I',t,t);
    EXECUTE format('REVOKE ALL ON us047_archive.%I FROM PUBLIC',t);
 END LOOP;
END $$;
-- Detach first: dropping a member in an update script leaves a stale extconfig OID.
ALTER EXTENSION postgresql_openai DROP TABLE ai.skill_verification;
ALTER EXTENSION postgresql_openai UPDATE TO '0.4.9';
COMMIT;
