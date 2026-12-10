\set ON_ERROR_STOP on
BEGIN;
SELECT ai.llm_query_cursor(
    'Extract line items, quantities, and units of measure.',
    ARRAY[201, 202]::bigint[], 'invoice_demo', 'invoice-items@1'
) AS cursor_name \gset
FETCH 1 FROM :"cursor_name";
FETCH ALL FROM :"cursor_name";
COMMIT;

BEGIN;
SELECT ai.llm_query_cursor(
    'Extract invoice numbers and delivery dates.',
    ARRAY[201, 202]::bigint[], 'invoice_demo', 'invoice-header@1'
) AS cursor_name \gset
FETCH ALL FROM :"cursor_name";
COMMIT;
