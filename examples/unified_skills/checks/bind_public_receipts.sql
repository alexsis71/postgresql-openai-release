\set ON_ERROR_STOP on
BEGIN;
SELECT ai.publish_skill(
    jsonb_build_object(
        'name', name, 'description', description, 'instructions', instructions,
        'catalog_objects', catalog_objects, 'sql_examples', sql_examples,
        'requires_snapshot', requires_snapshot, 'unified', unified,
        'verification', verification || '{"package":"material-receipts-public","sha256":"ddc23412c9f5d1596892b78becf08ce5b6b507857bfbeacc83e419c81f6a1c2a"}'
    ), 2
)
FROM ai.skill WHERE (name, version) = ('material-receipts', 1);

UPDATE ai.skill_binding SET skill_version = 2
WHERE (target_schema, target_function, skill_name, skill_version) =
      ('draft_author', 'warehouse_receipts', 'material-receipts', 1);
COMMIT;