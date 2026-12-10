\set ON_ERROR_STOP on
SELECT * FROM ai.invoice_headers ORDER BY document_id;

SELECT material, unit, SUM(quantity) AS total
FROM ai.invoice_items
GROUP BY material, unit
ORDER BY material;

SELECT i.material, m.category, i.unit, SUM(i.quantity) AS total
FROM ai.invoice_items AS i
LEFT JOIN invoice_demo.material AS m ON m.name = i.material
GROUP BY i.material, m.category, i.unit
ORDER BY i.material;
