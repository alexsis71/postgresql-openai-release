-- Схема reporting: открытые демонстрационные функции и представления.
-- Стиль и сигнатуры совместимы с репозиторными открытыми объектами:
-- reporting.material_receipts и reporting.material_receipts_grouped повторяют
-- benchmark/synthetic/canonical/reference.sql побайтово по телам.
-- Новые объекты — демонстрационные, класс SQL: LANGUAGE sql, только SELECT,
-- скалярные SUM/COUNT с явной NULL-политикой, BEGIN ATOMIC для табличных.
-- Это НЕ реализации экспериментального корпуса и не ожидания контрактов.

CREATE SCHEMA reporting;

-- ============ Открытая совместимость: контур material.operation ============

CREATE FUNCTION reporting.material_receipts(p_warehouse_id integer, p_material_id integer,
    p_date_from date, p_date_to date)
RETURNS numeric LANGUAGE sql STABLE STRICT RETURN (
    SELECT coalesce(sum(o.quantity), 0)
    FROM material.operation AS o
    WHERE o.warehouse_id = p_warehouse_id
      AND o.item_id = p_material_id
      AND o.operation_date >= p_date_from
      AND o.operation_date < p_date_to
      AND o.operation_type = 'receipt'
      AND o.status = 'posted'
);
COMMENT ON FUNCTION reporting.material_receipts(integer, integer, date, date) IS
    'Сумма проведённых поступлений материала на склад в kg за период [from,to). Пустой период/неизвестный склад или материал дают 0; NULL аргумент даёт NULL.';

CREATE FUNCTION reporting.material_receipts_grouped(p_material_id integer,
    p_date_from date, p_date_to date)
RETURNS TABLE (warehouse_id integer, quantity numeric)
LANGUAGE sql STABLE STRICT BEGIN ATOMIC
    SELECT o.warehouse_id, sum(o.quantity)
    FROM material.operation AS o
    WHERE o.item_id = p_material_id
      AND o.operation_date >= p_date_from AND o.operation_date < p_date_to
      AND o.operation_type = 'receipt' AND o.status = 'posted'
    GROUP BY o.warehouse_id;
END;
COMMENT ON FUNCTION reporting.material_receipts_grouped(integer, date, date) IS
    'Суммы проведённых поступлений материала по складам за период [from,to). Ключ warehouse_id integer, мера numeric, отсутствующие ключи не возвращаются.';

-- ============ Демонстрационные объекты контура material ============

CREATE FUNCTION reporting.consumption_total(p_item_id integer, p_date_from date, p_date_to date)
RETURNS numeric LANGUAGE sql STABLE STRICT RETURN (
    SELECT coalesce(sum(o.quantity), 0)
    FROM material.operation AS o
    WHERE o.item_id = p_item_id
      AND o.operation_date >= p_date_from
      AND o.operation_date < p_date_to
      AND o.operation_type = 'consumption'
      AND o.status = 'posted'
);
COMMENT ON FUNCTION reporting.consumption_total(integer, date, date) IS
    'Демонстрация скалярного SUM: проведённый расход материала в kg за период [from,to). Пустой период даёт 0, NULL-аргумент даёт NULL.';

CREATE FUNCTION reporting.issues_by_department(p_day_from date, p_day_to date)
RETURNS TABLE (department_id integer, quantity bigint)
LANGUAGE sql STABLE BEGIN ATOMIC
    SELECT i.department_id, sum(i.quantity)
    FROM material.issue AS i
    WHERE i.day >= p_day_from AND i.day < p_day_to
    GROUP BY i.department_id;
END;
COMMENT ON FUNCTION reporting.issues_by_department(date, date) IS
    'Демонстрация группированного отчёта: суммы выдач по подразделениям за период [from,to). Ключ department_id integer, мера bigint (SUM integer -> bigint). Функция не STRICT: NULL-период допустим и даёт пустой результат.';

CREATE FUNCTION reporting.issue_events_count(p_day_from date, p_day_to date)
RETURNS bigint LANGUAGE sql STABLE RETURN (
    SELECT count(*)
    FROM material.issue AS i
    WHERE i.day >= p_day_from AND i.day < p_day_to
);
COMMENT ON FUNCTION reporting.issue_events_count(date, date) IS
    'Демонстрация скалярного COUNT: число выдач за период [from,to). Пустой период даёт 0. Не STRICT: NULL-аргумент даёт пустое сравнение и 0.';

CREATE VIEW reporting.material_movement_daily AS
    SELECT o.operation_date,
           o.item_id,
           sum(o.quantity) FILTER (WHERE o.operation_type = 'receipt')     AS receipt_kg,
           sum(o.quantity) FILTER (WHERE o.operation_type = 'consumption') AS consumption_kg
    FROM material.operation AS o
    WHERE o.status = 'posted'
    GROUP BY o.operation_date, o.item_id;
COMMENT ON VIEW reporting.material_movement_daily IS
    'Демонстрационное представление: движение по дням и материалам, только проведённые операции; единицы kg. Отсутствие строки означает отсутствие операций.';

CREATE VIEW reporting.department_issue_summary AS
    SELECT d.id AS department_id,
           d.label,
           count(i.id) AS issue_count,
           coalesce(sum(i.quantity), 0) AS total_quantity
    FROM material.department AS d
    LEFT JOIN material.issue AS i ON i.department_id = d.id
    GROUP BY d.id, d.label;
COMMENT ON VIEW reporting.department_issue_summary IS
    'Демонстрация LEFT JOIN и NULL-политики: все подразделения, включая без выдач (issue_count = 0, total_quantity = 0).';

-- ============ Демонстрационные объекты контура service ============

CREATE FUNCTION reporting.completed_revenue(p_customer_id integer,
    p_from timestamp without time zone, p_to timestamp without time zone)
RETURNS numeric LANGUAGE sql STABLE STRICT BEGIN ATOMIC
    SELECT coalesce(sum(e.amount), 0)
    FROM service.service_event AS e
    WHERE e.customer_id = p_customer_id
      AND e.occurred_at >= p_from AND e.occurred_at < p_to
      AND e.status = 'completed';
END;
COMMENT ON FUNCTION reporting.completed_revenue(integer, timestamp, timestamp) IS
    'Демонстрация скалярного SUM во второй области: стоимость завершённых услуг клиента за период [from,to). Пустой период даёт 0, NULL-аргумент даёт NULL.';

CREATE FUNCTION reporting.completed_event_count(p_from timestamp without time zone,
    p_to timestamp without time zone)
RETURNS bigint LANGUAGE sql STABLE RETURN (
    SELECT count(*)
    FROM service.service_event AS e
    WHERE e.occurred_at >= p_from AND e.occurred_at < p_to
      AND e.status = 'completed'
);
COMMENT ON FUNCTION reporting.completed_event_count(timestamp, timestamp) IS
    'Демонстрация скалярного COUNT: число завершённых услуг за период [from,to).';

CREATE FUNCTION reporting.revenue_by_service_type(p_from timestamp without time zone,
    p_to timestamp without time zone)
RETURNS TABLE (service_type_id integer, revenue numeric, events bigint)
LANGUAGE sql STABLE BEGIN ATOMIC
    SELECT e.service_type_id, sum(e.amount), count(*)
    FROM service.service_event AS e
    WHERE e.occurred_at >= p_from AND e.occurred_at < p_to
      AND e.status = 'completed'
    GROUP BY e.service_type_id;
END;
COMMENT ON FUNCTION reporting.revenue_by_service_type(timestamp, timestamp) IS
    'Демонстрация группированного отчёта по второй области: завершённая выручка и число услуг по видам за период [from,to). Отсутствующие виды не возвращаются.';

CREATE VIEW reporting.customer_service_summary AS
    SELECT c.id AS customer_id,
           c.name,
           c.tier,
           count(e.id) FILTER (WHERE e.status = 'completed') AS completed_events,
           coalesce(sum(e.amount) FILTER (WHERE e.status = 'completed'), 0) AS completed_revenue,
           count(e.id) FILTER (WHERE e.status = 'cancelled') AS cancelled_events
    FROM service.customer AS c
    LEFT JOIN service.service_event AS e ON e.customer_id = c.id
    GROUP BY c.id, c.name, c.tier;
COMMENT ON VIEW reporting.customer_service_summary IS
    'Демонстрация LEFT JOIN и NULL-политики по второй области: все клиенты, включая без услуг (счётчики 0, выручка 0).';
