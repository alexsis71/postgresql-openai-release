# Поступления на склад в килограммах

[English](../developer_guide_case_study.md) · [Руководство разработчика](developer_guide.md) · [Месячный отчёт по ГРС](grs_monthly_report.md)

## 1. Определите ожидаемый результат

Сколько материала официально поступило на склад № 1 в марте 2026 года? Учитывайте проведённые поступления по дате операции. Исключите черновики, расход и 1 апреля. Подготовьте отдельную учебную базу по разделу 2 руководства разработчика. Выполняйте запросы в psql от имени `knowledge_author`. Для первых проверок после установки модель не нужна.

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

На первый склад поступило 10 + 5 + 7 = 22 кг, на второй — 12 + 6 = 18 кг. Убедитесь, что назначена версия `material-receipts@1`. Она также задаёт нулевой результат для пустого периода. Отдельный проверочный пакет не нужен.

## 2. Подготовьте функцию и изучите черновик

Здесь нужна настроенная модель. Выполните блок один раз для новой функции.

```sql
SET ai.model_profile = 'knowledge_demo';
SET ai.reviewer_profile = 'knowledge_demo';
SELECT draft_id, assumptions, review, applied_skills
FROM ai.prepare_func('draft_author.warehouse_receipts',
  'Calculate official receipts in kilograms for one warehouse over a period. Pass the warehouse and both dates as arguments.') \gset wh_
\echo :wh_assumptions :wh_review :wh_applied_skills
```

Если идентификатор отсутствует или рецензент нашёл ошибку, остановитесь. Устраните противоречия до следующей попытки. В SQL проверьте сигнатуру, условия отбора, результат за пустой период и границы полуинтервала дат.

```sql
SELECT ai.check_draft_text(:'wh_draft_id');
SELECT candidate_sql, provenance FROM ai.export_draft(:'wh_draft_id');
```

## 3. Примените черновик в транзакции

```sql
BEGIN;
SELECT * FROM ai.apply_draft(:'wh_draft_id');
```

Продолжайте только при статусе `applied` и указанной ниже сигнатуре. В остальных случаях выполните `ROLLBACK;` и изучите причину.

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

Ожидается пустой результат. При расхождении или ошибке выполните `ROLLBACK;`. Если все проверки прошли и вы хотите сохранить функцию, выполните `COMMIT;`. Затем изучите описание объекта.

```sql
SELECT jsonb_pretty(ai.describe_contract('draft_author.warehouse_receipts(integer,date,date)'));
```

Ручная сверка не меняет `behavior.status`. При изменении требований опубликуйте новую версию Skill, смените привязку, подготовьте замену с `p_replace => true` и повторите проверки.
