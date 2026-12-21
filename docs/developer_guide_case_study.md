# Warehouse receipts in kilograms

[Русский](ru/developer_guide_case_study.md) · [Developer guide](developer_guide.md) · [Monthly report in Russian](ru/grs_monthly_report.md)

## 1. Establish the expected result

How much material did warehouse 1 officially receive in March 2026? Count posted receipts by operation date. Exclude drafts, consumption and April 1. Use a fresh demo database and the setup in section 2 of the developer guide. Run the following in psql as `knowledge_author`. The first checks work offline after installation.

```sql
\set ON_ERROR_STOP on
SELECT warehouse_id, sum(quantity) AS kg
FROM material.operation
WHERE operation_type = 'receipt' AND status = 'posted'
  AND operation_date >= DATE '2026-03-01' AND operation_date < DATE '2026-04-01'
GROUP BY warehouse_id ORDER BY warehouse_id;

SELECT b.skill_name, b.skill_version, s.unified->'facts' AS decisions
FROM ai.skill_binding b JOIN ai.skill s
  ON (s.name, s.version) = (b.skill_name, b.skill_version)
WHERE b.target_schema = 'draft_author' AND b.target_function = 'warehouse_receipts';
```

Warehouse 1 has 10 + 5 + 7 = 22 kg. Warehouse 2 has 12 + 6 = 18 kg. Check that the installer bound `material-receipts@1`. Its rules also specify zero for an empty period. No extra verification package is needed.

## 2. Prepare and inspect the function

These calls require the configured model. Run this once for a new function.

```sql
SET ai.model_profile = 'knowledge_demo';
SET ai.reviewer_profile = 'knowledge_demo';
SELECT draft_id, assumptions, review, applied_skills
FROM ai.prepare_func('draft_author.warehouse_receipts',
  'Calculate official receipts in kilograms for one warehouse over a period. Pass the warehouse and both dates as arguments.') \gset wh_
\echo :wh_assumptions :wh_review :wh_applied_skills
```

Stop if the ID is missing or the review raises an issue. Resolve conflicting requirements before generating another draft. Check the signature, filters, empty period and half-open date interval in the SQL.

```sql
SELECT ai.check_draft_text(:'wh_draft_id');
SELECT candidate_sql, provenance FROM ai.export_draft(:'wh_draft_id');
```

## 3. Apply inside a transaction

```sql
BEGIN;
SELECT * FROM ai.apply_draft(:'wh_draft_id');
```

Continue only for `applied` and the signature below. Otherwise run `ROLLBACK;` and inspect the details.

```sql
WITH cases(warehouse, lo, hi, expected) AS (
  VALUES (1, DATE '2026-03-01', DATE '2026-04-01', 22::numeric),
         (2, DATE '2026-03-01', DATE '2026-04-01', 18),
         (1, DATE '2026-02-01', DATE '2026-03-01', 0),
         (1, DATE '2026-04-01', DATE '2026-04-02', 3)
), results AS MATERIALIZED (
  SELECT *, draft_author.warehouse_receipts(warehouse, lo, hi) AS actual FROM cases
)
SELECT * FROM results WHERE actual IS DISTINCT FROM expected;
```

Expect no differences. Run `ROLLBACK;` on any mismatch or error. If all checks pass and you want to keep the function, run `COMMIT;`. Then inspect the published object.

```sql
SELECT jsonb_pretty(ai.describe_contract('draft_author.warehouse_receipts(integer,date,date)'));
```

Manual checks do not change `behavior.status`. If requirements change, publish a new Skill version, change the binding, prepare a replacement with `p_replace => true` and repeat the checks.
