\set ON_ERROR_STOP on

DO $demo$
BEGIN
    IF to_regnamespace('material') IS NOT NULL OR to_regnamespace('service') IS NOT NULL
       OR to_regnamespace('reporting') IS NOT NULL OR to_regnamespace('draft_author') IS NOT NULL THEN
        RAISE EXCEPTION 'Install the demo in a fresh database';
    END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'knowledge_author') THEN
        CREATE ROLE knowledge_author LOGIN;
    END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'knowledge_reader') THEN
        CREATE ROLE knowledge_reader NOLOGIN;
    END IF;
END
$demo$;

CREATE EXTENSION IF NOT EXISTS ai_fdw CASCADE;
CREATE EXTENSION IF NOT EXISTS postgresql_openai;
\ir ../../synthetic_lab/schema/01_material.sql
\ir ../../synthetic_lab/schema/02_service.sql
\ir ../../synthetic_lab/schema/03_reporting.sql
\ir ../../synthetic_lab/schema/04_seed_canonical.sql
\ir ../unified_skills/skills.sql
\ir ../knowledge_layer/interactive_test_grants.sql
\ir ../knowledge_layer/grant_interactive_demo.sql
\ir ../knowledge_layer/grant_material_demo.sql

INSERT INTO ai.catalog_snapshot (captured_at,database_name,schema_name,metadata,sample_manifest,profile,model,synopsis)
SELECT now(),current_database(),s,ai._collect_catalog(s),'{}','knowledge_demo','local-catalog','Schema only'
FROM unnest(ARRAY['material','service']) s;
