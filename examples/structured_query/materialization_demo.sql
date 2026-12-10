\set ON_ERROR_STOP on
\echo Direct self-join
EXPLAIN (ANALYZE, VERBOSE)
SELECT a.material, a.quantity, b.quantity
FROM ai.invoice_items AS a
JOIN ai.invoice_items AS b ON a.material = b.material;

\echo Self-join with a materialized CTE
EXPLAIN (ANALYZE, VERBOSE)
WITH extracted AS MATERIALIZED (
    SELECT * FROM ai.invoice_items
)
SELECT a.material, a.quantity, b.quantity
FROM extracted AS a
JOIN extracted AS b ON a.material = b.material;
