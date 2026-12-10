\set ON_ERROR_STOP on
SELECT t.document_id, t.material, t.quantity, t.unit
FROM ai.llm_query(
    'Extract line items, quantities, and units of measure.',
    ARRAY[201, 202]::bigint[], 'invoice_demo',
    '[{"name":"document_id","type":"bigint"},{"name":"material","type":"text"},
      {"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]'::jsonb,
    'invoice-items@1'
) AS t(document_id bigint, material text, quantity numeric, unit text)
ORDER BY t.document_id, t.material;

SELECT t.material, m.category, t.unit, SUM(t.quantity) AS total
FROM ai.llm_query(
    'Extract line items, quantities, and units of measure.',
    ARRAY[201, 202]::bigint[], 'invoice_demo',
    '[{"name":"document_id","type":"bigint"},{"name":"material","type":"text"},
      {"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]'::jsonb,
    'invoice-items@1'
) AS t(document_id bigint, material text, quantity numeric, unit text)
LEFT JOIN invoice_demo.material AS m ON m.name = t.material
GROUP BY t.material, m.category, t.unit
ORDER BY t.material;
