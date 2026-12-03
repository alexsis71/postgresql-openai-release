-- Схема material: два контура, фактически существующие в репозитории
-- postgresql-semantic-contracts, с сохранением имён таблиц/колонок/ограничений.
-- Контур движения материалов  — benchmark/synthetic/canonical/fixture.sql
--   (warehouse, item, item_tag, operation).
-- Контур выдачи материалов    — benchmark/synthetic/schema/v1.sql
--   (department, issue, issue_tag).
-- Добавлены только: индексы на FK-колонки (practice: FK-колонки не индексируются
-- автоматически) и две факультативные колонки operation (recorded_at, transport_load).
-- Отчётные функции material_receipts/material_receipts_grouped используют исходные
-- колонки и остаются совместимыми.

CREATE SCHEMA material;

SET search_path TO material;

-- ============ Контур движения материалов (canonical) ============

CREATE TABLE material.warehouse (
    id integer PRIMARY KEY
);
COMMENT ON TABLE material.warehouse IS
    'Склад. Зерно: одна строка на склад. Используется отчётным объектом reporting.material_receipts.';
COMMENT ON COLUMN material.warehouse.id IS 'Идентификатор склада (integer, PK).';

CREATE TABLE material.item (
    id integer PRIMARY KEY,
    unit text NOT NULL CHECK (unit = 'kg')
);
COMMENT ON TABLE material.item IS
    'Материал. Зерно: одна строка на материал. Единица измерения количества во всём контуре — килограммы (kg).';
COMMENT ON COLUMN material.item.id IS 'Идентификатор материала (integer, PK).';
COMMENT ON COLUMN material.item.unit IS 'Единица измерения количества. Ограничена значением ''kg''; количество агрегируется только внутри одной единицы.';

CREATE TABLE material.item_tag (
    item_id integer REFERENCES material.item,
    tag text,
    PRIMARY KEY (item_id, tag)
);
COMMENT ON TABLE material.item_tag IS
    'Классификация материала. Связь 1:N к item: у материала 0..N тегов. JOIN с этой таблицей даёт fan-out (контролируемый сценарий P4b/M01).';
COMMENT ON COLUMN material.item_tag.item_id IS 'FK на material.item.id (часть составного PK).';
COMMENT ON COLUMN material.item_tag.tag IS 'Тег материала (text, часть составного PK). Материал может не иметь ни одного тега.';

CREATE TABLE material.operation (
    id integer PRIMARY KEY,
    warehouse_id integer NOT NULL REFERENCES material.warehouse,
    item_id integer NOT NULL REFERENCES material.item,
    operation_date date NOT NULL,
    operation_type text NOT NULL CHECK (operation_type IN ('receipt', 'consumption')),
    status text NOT NULL CHECK (status IN ('posted', 'draft')),
    quantity numeric NOT NULL CHECK (quantity > 0),
    recorded_at timestamp without time zone NOT NULL,
    transport_load double precision
);
CREATE INDEX operation_warehouse_idx ON material.operation (warehouse_id);
CREATE INDEX operation_item_idx ON material.operation (item_id);
CREATE INDEX operation_period_idx ON material.operation (operation_date, warehouse_id, item_id);
COMMENT ON TABLE material.operation IS
    'Операция движения материала (поступление/расход). Зерно: одна строка на операцию. Количественная мера: SUM(quantity) в kg при status = ''posted''.';
COMMENT ON COLUMN material.operation.id IS 'Идентификатор операции (integer, PK).';
COMMENT ON COLUMN material.operation.warehouse_id IS 'FK на material.warehouse.id: склад-участник операции. Для receipt — склад поступления.';
COMMENT ON COLUMN material.operation.item_id IS 'FK на material.item.id: материал операции.';
COMMENT ON COLUMN material.operation.operation_date IS 'Дата операции (date). Отчётная дата: именно она используется в периодах [from,to) отчётных функций.';
COMMENT ON COLUMN material.operation.operation_type IS 'Тип: ''receipt'' (поступление) или ''consumption'' (расход). В показатель поступлений входят только ''receipt''.';
COMMENT ON COLUMN material.operation.status IS 'Статус: ''posted'' (проведена) или ''draft'' (черновик). В показатель поступлений (SUM(quantity) контура движения) входит только ''posted''; ''draft'' исключается фильтром этого показателя. Правило относится к показателю поступлений, а не ко всем возможным отчётам.';
COMMENT ON COLUMN material.operation.quantity IS 'Количество в kg (numeric > 0), допускаются дробные значения (например 3.750). NULL не допускается.';
COMMENT ON COLUMN material.operation.recorded_at IS 'Момент внесения операции в учёт (timestamp without time zone, UTC-интерпретация стенда). В отчётности не используется; служит свидетелем диапазона дат.';
COMMENT ON COLUMN material.operation.transport_load IS 'Приблизительная транспортная загрузка (double precision, 0..1, доля вместимости). NULL, если загрузка не измерена. Не является мерой отчётности.';

-- ============ Контур выдачи материалов (issue) ============

CREATE TABLE material.department (
    id integer PRIMARY KEY CHECK (id > 0),
    label text NOT NULL UNIQUE
);
COMMENT ON TABLE material.department IS
    'Подразделение-получатель. Зерно: одна строка на подразделение. Метки ''Unit N'' соответствуют генератору репозитория generator/v1.sql.';
COMMENT ON COLUMN material.department.id IS 'Идентификатор подразделения (integer > 0, PK).';
COMMENT ON COLUMN material.department.label IS 'Название подразделения (text, UNIQUE).';

CREATE TABLE material.issue (
    id integer PRIMARY KEY CHECK (id > 0),
    department_id integer NOT NULL REFERENCES material.department,
    day date NOT NULL,
    quantity integer NOT NULL CHECK (quantity > 0)
);
CREATE INDEX issue_period_department_idx ON material.issue (day, department_id);
CREATE INDEX issue_department_idx ON material.issue (department_id);
COMMENT ON TABLE material.issue IS
    'Выдача материала подразделению. Зерно: одна строка на выдачу (issue.id). Подразделение владеет выдачами на зерне issue.id.';
COMMENT ON COLUMN material.issue.id IS 'Идентификатор выдачи (integer > 0, PK).';
COMMENT ON COLUMN material.issue.department_id IS 'FK на material.department.id: подразделение-получатель.';
COMMENT ON COLUMN material.issue.day IS 'Дата выдачи (date). Временна́я колонка отчётов; периоды [starts, ends).';
COMMENT ON COLUMN material.issue.quantity IS 'Количество (integer > 0) в условных синтетических единицах выдачи. Единица не совместима с kg контура движения: SUM(quantity) выдач и SUM(quantity) операций смешивать нельзя.';

CREATE TABLE material.issue_tag (
    issue_id integer REFERENCES material.issue,
    tag text,
    PRIMARY KEY (issue_id, tag)
);
COMMENT ON TABLE material.issue_tag IS
    'Классификация выдачи. Связь 1:N к issue: у выдачи 0..N тегов; часть выдач без тегов. JOIN даёт fan-out (сценарий M13/bad_join).';
COMMENT ON COLUMN material.issue_tag.issue_id IS 'FK на material.issue.id (часть составного PK).';
COMMENT ON COLUMN material.issue_tag.tag IS 'Тег выдачи (text, часть составного PK): registered, reviewed, urgent.';
