\set ON_ERROR_STOP on
BEGIN;
DO $guard$
BEGIN
    IF current_database() <> 'structured_query_demo'
        OR to_regclass('invoice_demo.material') IS NULL
    THEN
        RAISE EXCEPTION 'Run cleanup only after setup in structured_query_demo';
    END IF;
END
$guard$;

DROP FOREIGN TABLE ai.invoice_items, ai.invoice_headers;
DROP USER MAPPING FOR CURRENT_USER SERVER invoice_demo_api;
DROP SERVER invoice_demo_api;
DELETE FROM ai.model_profile WHERE profile = 'invoice_demo';
DELETE FROM ai_fdw.secret WHERE name = 'invoice_demo_key';
DELETE FROM ai.skill WHERE name IN ('invoice-items', 'invoice-header') AND version = 1;
DELETE FROM ai.structured_document
WHERE (id IN (201, 202) AND source = 'invoice_demo_en')
   OR (id IN (101, 102) AND source = 'invoice_demo_ru');
DROP TABLE invoice_demo.material;
DROP SCHEMA invoice_demo;
COMMIT;
