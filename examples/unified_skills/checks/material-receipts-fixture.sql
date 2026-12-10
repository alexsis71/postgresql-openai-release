-- An independent public fixture for the existing receipt checks.
INSERT INTO material.warehouse VALUES (71), (72), (73);
INSERT INTO material.item VALUES (91, 'kg');
INSERT INTO material.operation
    (id, warehouse_id, item_id, operation_date, operation_type, status, quantity, recorded_at)
VALUES
    (501, 71, 91, '2026-03-09', 'receipt', 'posted', 4.5, '2026-03-09'),
    (502, 71, 91, '2026-03-12', 'receipt', 'posted', 7,   '2026-03-12'),
    (503, 71, 91, '2026-03-13', 'receipt', 'posted', 8,   '2026-03-13'),
    (504, 71, 91, '2026-03-08', 'receipt', 'posted', 12,  '2026-03-08'),
    (505, 71, 91, '2026-03-11', 'receipt', 'draft',  6,   '2026-03-11'),
    (506, 71, 91, '2026-03-10', 'consumption', 'posted', 9, '2026-03-10'),
    (507, 72, 91, '2026-03-11', 'receipt', 'posted', 15,  '2026-03-11');