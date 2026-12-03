-- Канонические строки material_receipts (benchmark/synthetic/canonical/fixture.sql)
-- со значениями канонических колонок, сохранёнными побайтово (значения, не файл).
-- id 1..8, склад 1..2, материал 101 и его теги зарезервированы под канон;
-- генератор создаёт идентификаторы вне этих диапазонов.
-- recorded_at — не каноническая колонка стенда: детерминированный свидетель
-- (operation_date 09:00:00 + 1 день). transport_load = NULL (не измерена).

INSERT INTO material.warehouse (id) VALUES (1), (2);
INSERT INTO material.item (id, unit) VALUES (101, 'kg');
INSERT INTO material.item_tag (item_id, tag) VALUES (101, 'critical'), (101, 'warehouse');

INSERT INTO material.operation (id, warehouse_id, item_id, operation_date, operation_type, status, quantity, recorded_at) VALUES
    (1,1,101,'2026-03-01','receipt','posted',10, timestamp '2026-03-02 09:00:00'),
    (2,1,101,'2026-03-10','receipt','posted',5,  timestamp '2026-03-11 09:00:00'),
    (3,1,101,'2026-03-15','receipt','posted',7,  timestamp '2026-03-16 09:00:00'),
    (4,1,101,'2026-03-25','receipt','draft',8,   timestamp '2026-03-26 09:00:00'),
    (5,1,101,'2026-03-28','consumption','posted',4, timestamp '2026-03-29 09:00:00'),
    (6,1,101,'2026-04-01','receipt','posted',3,  timestamp '2026-04-02 09:00:00'),
    (7,2,101,'2026-03-05','receipt','posted',12, timestamp '2026-03-06 09:00:00'),
    (8,2,101,'2026-03-20','receipt','posted',6,  timestamp '2026-03-21 09:00:00');
