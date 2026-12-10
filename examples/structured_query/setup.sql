\set ON_ERROR_STOP on
BEGIN;
DO $guard$
BEGIN
    IF current_database() <> 'structured_query_demo'
        OR to_regnamespace('invoice_demo') IS NOT NULL
        OR to_regclass('ai.invoice_items') IS NOT NULL
        OR to_regclass('ai.invoice_headers') IS NOT NULL
        OR EXISTS (SELECT FROM ai.model_profile WHERE profile = 'invoice_demo')
        OR EXISTS (SELECT FROM pg_foreign_server WHERE srvname = 'invoice_demo_api')
        OR EXISTS (SELECT FROM ai_fdw.secret WHERE name = 'invoice_demo_key')
        OR EXISTS (SELECT FROM ai.skill WHERE name IN ('invoice-items', 'invoice-header') AND version = 1)
        OR EXISTS (SELECT FROM ai.structured_document WHERE id IN (101, 102, 201, 202)
                   OR source IN ('invoice_demo_en', 'invoice_demo_ru'))
    THEN
        RAISE EXCEPTION 'Use a fresh dedicated database named structured_query_demo';
    END IF;
END
$guard$;

CREATE SCHEMA invoice_demo;
CREATE TABLE invoice_demo.material (
    name text PRIMARY KEY,
    category text NOT NULL
);
INSERT INTO invoice_demo.material VALUES
    ('Aluminum', 'Nonferrous'), ('Copper', 'Nonferrous'), ('Sheet steel', 'Ferrous');

CREATE SERVER invoice_demo_api FOREIGN DATA WRAPPER ai_fdw
    OPTIONS (base_url :'model_base_url', timeout_ms '120000');

CREATE USER MAPPING FOR CURRENT_USER SERVER invoice_demo_api;

INSERT INTO ai.model_profile (profile, endpoint, model, server_name)
VALUES ('invoice_demo', rtrim(:'model_base_url', '/') || '/chat/completions',
        :'model_id', 'invoice_demo_api');

\ir demo_documents.sql
\ir skills.sql

CREATE FOREIGN TABLE ai.invoice_items (
    document_id bigint, material text, quantity numeric, unit text
) SERVER invoice_demo_api OPTIONS (
    resource 'structured_query', source 'invoice_demo_en',
    profile 'invoice_demo', skill 'invoice-items@1');

CREATE FOREIGN TABLE ai.invoice_headers (
    document_id bigint, document_no text, delivery_date date
) SERVER invoice_demo_api OPTIONS (
    resource 'structured_query', source 'invoice_demo_en',
    profile 'invoice_demo', skill 'invoice-header@1');

COMMIT;
