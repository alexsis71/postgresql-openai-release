-- Схема service: независимая предметная область «расчёт услуг».
-- Предметные правила — предложение Qwen до утверждения владельцем
-- (см. docs/service_domain.md, раздел «Правила, требующие утверждения»).

CREATE SCHEMA service;

CREATE TABLE service.customer (
    id integer PRIMARY KEY CHECK (id > 0),
    name text NOT NULL UNIQUE,
    tier smallint NOT NULL CHECK (tier BETWEEN 1 AND 3),
    region text,
    registered_on date NOT NULL
);
COMMENT ON TABLE service.customer IS
    'Клиент услуг. Зерно: одна строка на клиента. Часть клиентов намеренно не имеет ни одной оказанной услуги.';
COMMENT ON COLUMN service.customer.id IS 'Идентификатор клиента (integer > 0, PK).';
COMMENT ON COLUMN service.customer.name IS 'Название клиента (text, UNIQUE), синтетическое.';
COMMENT ON COLUMN service.customer.tier IS 'Уровень обслуживания (smallint 1..3): 1 — ключевые, 2 — обычные, 3 — малоактивные.';
COMMENT ON COLUMN service.customer.region IS 'Регион обслуживания (text). NULL — регион не указан (политика NULL для группировок).';
COMMENT ON COLUMN service.customer.registered_on IS 'Дата регистрации клиента (date). В расчёте показателей не участвует.';

CREATE TABLE service.service_type (
    id integer PRIMARY KEY CHECK (id > 0),
    label text NOT NULL UNIQUE,
    unit text NOT NULL CHECK (unit IN ('hour', 'visit', 'unit')),
    base_price numeric(12,2) NOT NULL CHECK (base_price > 0)
);
COMMENT ON TABLE service.service_type IS
    'Вид услуги. Зерно: одна строка на вид. Справочник для группировок показателей.';
COMMENT ON COLUMN service.service_type.id IS 'Идентификатор вида услуги (integer > 0, PK).';
COMMENT ON COLUMN service.service_type.label IS 'Название вида услуги (text, UNIQUE), синтетическое.';
COMMENT ON COLUMN service.service_type.unit IS 'Единица оказания: ''hour'' (часы), ''visit'' (визит), ''unit'' (единица). quantity события измеряется в этой единице. SUM(quantity) событий допустим только внутри одной единицы (один вид услуги или группа видов с одной единицей); смешивать hour/visit/unit в одной сумме нельзя.';
COMMENT ON COLUMN service.service_type.base_price IS 'Базовая цена за единицу (numeric(12,2) > 0), валюта условная. Фактическая стоимость считается по тарифу события, не по базовой цене.';

CREATE TABLE service.tariff (
    id integer PRIMARY KEY CHECK (id > 0),
    service_type_id integer NOT NULL REFERENCES service.service_type,
    name text NOT NULL,
    rate numeric(12,4) NOT NULL CHECK (rate >= 0),
    valid_from date NOT NULL,
    valid_to date,
    priority smallint NOT NULL DEFAULT 0,
    UNIQUE (service_type_id, name),
    UNIQUE (id, service_type_id),
    CHECK (valid_to IS NULL OR valid_to >= valid_from)
);
CREATE INDEX tariff_service_type_idx ON service.tariff (service_type_id);
CREATE INDEX tariff_validity_idx ON service.tariff (service_type_id, valid_from);
COMMENT ON TABLE service.tariff IS
    'Тариф вида услуги. Зерно: одна строка на (вид, тариф). Связь 1:N от service_type: у вида 1..N действующих в период тарифов — источник fan-out при JOIN вид→тарифы.';
COMMENT ON COLUMN service.tariff.id IS 'Идентификатор тарифа (integer > 0, PK). Парно service_type_id образует FK-мишень событий.';
COMMENT ON COLUMN service.tariff.service_type_id IS 'FK на service.service_type.id: вид услуги тарифа.';
COMMENT ON COLUMN service.tariff.name IS 'Название тарифа в пределах вида (UNIQUE(service_type_id, name)): standard, premium, promo.';
COMMENT ON COLUMN service.tariff.rate IS 'Ставка за единицу (numeric(12,4) >= 0). Предметное правило: amount события = round(quantity * rate, 2) тарифа события.';
COMMENT ON COLUMN service.tariff.valid_from IS 'Дата начала действия (date), включительно.';
COMMENT ON COLUMN service.tariff.valid_to IS 'Дата окончания действия (date), включительно. NULL — тариф открыт («бессрочный»), политика NULL для временных фильтров.';
COMMENT ON COLUMN service.tariff.priority IS 'Приоритет тарифа (smallint >= 0), порядок перебора при выборе. Не влияет на показатели.';

CREATE TABLE service.service_event (
    id bigint PRIMARY KEY CHECK (id > 0),
    customer_id integer NOT NULL REFERENCES service.customer,
    service_type_id integer NOT NULL REFERENCES service.service_type,
    tariff_id integer NOT NULL REFERENCES service.tariff,
    tariff_service_type_id integer NOT NULL,
    occurred_at timestamp without time zone NOT NULL,
    service_date date GENERATED ALWAYS AS (occurred_at::date) STORED,
    quantity numeric(12,3) NOT NULL CHECK (quantity > 0),
    amount numeric(14,2) NOT NULL CHECK (amount >= 0),
    status text NOT NULL CHECK (status IN ('completed', 'cancelled', 'in_progress')),
    duration_minutes integer CHECK (duration_minutes > 0),
    utilization double precision CHECK (utilization >= 0 AND utilization <= 1),
    CONSTRAINT service_event_tariff_consistency
        FOREIGN KEY (tariff_id, tariff_service_type_id)
        REFERENCES service.tariff (id, service_type_id),
    CONSTRAINT service_event_type_tariff_match
        CHECK (service_type_id = tariff_service_type_id)
);
CREATE INDEX service_event_customer_idx ON service.service_event (customer_id);
CREATE INDEX service_event_type_idx ON service.service_event (service_type_id);
CREATE INDEX service_event_tariff_idx ON service.service_event (tariff_id);
CREATE INDEX service_event_period_idx ON service.service_event (occurred_at);
CREATE INDEX service_event_date_idx ON service.service_event (service_date);
COMMENT ON TABLE service.service_event IS
    'Оказанная услуга (событие). Зерно: одна строка на событие. Меры: SUM(amount) — стоимость, COUNT(*) — количество. В показатели выручки и количества завершённых входит только status = ''completed''; это правило конкретных показателей, а не запрет для всех возможных отчётов.';
COMMENT ON COLUMN service.service_event.id IS 'Идентификатор события (bigint > 0, PK).';
COMMENT ON COLUMN service.service_event.customer_id IS 'FK на service.customer.id: клиент. Клиент владеет событиями 1:N.';
COMMENT ON COLUMN service.service_event.service_type_id IS 'FK на service.service_type.id: вид услуги. CHECK service_event_type_tariff_match требует равенства виду тарифа (tariff_service_type_id).';
COMMENT ON COLUMN service.service_event.tariff_id IS 'FK на service.tariff.id: применённый тариф. Составной FK с tariff_service_type_id гарантирует согласованность вида услуги и тарифа.';
COMMENT ON COLUMN service.service_event.tariff_service_type_id IS 'Дубликат service_type_id тарифа для составного FK-ограничения согласованности; CHECK service_event_type_tariff_match приравнивает его к service_type_id события. Не аналитическая колонка.';
COMMENT ON COLUMN service.service_event.occurred_at IS 'Момент оказания (timestamp without time zone, UTC-интерпретация стенда). Первичная временна́я колонка отчётов, периоды [from,to).';
COMMENT ON COLUMN service.service_event.service_date IS 'Календарная дата оказания (date, GENERATED ALWAYS AS occurred_at::date STORED). Вторичная временна́я колонка: служит свидетелем сценария подмены временной колонки; всегда согласована с occurred_at.';
COMMENT ON COLUMN service.service_event.quantity IS 'Количество оказанного в единице вида услуги (numeric(12,3) > 0), допускаются дробные (например 1.500 часа).';
COMMENT ON COLUMN service.service_event.amount IS 'Стоимость события (numeric(14,2) >= 0). Предметное правило: amount = round(quantity * rate тарифа, 2). Денежные значения никогда не double precision.';
COMMENT ON COLUMN service.service_event.status IS 'Статус: ''completed'' (завершено), ''cancelled'' (отменено), ''in_progress'' (в работе). Завершённая операция — только ''completed''. В выручку и счётчик завершённых входит только ''completed'', ''cancelled'' учитывается отдельно; иные отчёты могут определять собственные статусные фильтры.';
COMMENT ON COLUMN service.service_event.duration_minutes IS 'Фактическая длительность (integer > 0, минуты). NULL для отменённых и части незавершённых событий (политика NULL: агрегаты игнорируют NULL).';
COMMENT ON COLUMN service.service_event.utilization IS 'Приблизительная загрузка исполнителя (double precision 0..1) — предметно приближённая величина. NULL, если не измерена. Не денежная мера.';

CREATE TABLE service.service_event_tag (
    event_id bigint REFERENCES service.service_event,
    tag text,
    PRIMARY KEY (event_id, tag)
);
COMMENT ON TABLE service.service_event_tag IS
    'Классификация события. Связь 1:N к service_event: у события 0..3 тегов. JOIN даёт fan-out (аналог material.item_tag в другой области).';
COMMENT ON COLUMN service.service_event_tag.event_id IS 'FK на service.service_event.id (часть составного PK).';
COMMENT ON COLUMN service.service_event_tag.tag IS 'Тег события (text, часть составного PK): verified, audited, priority.';
