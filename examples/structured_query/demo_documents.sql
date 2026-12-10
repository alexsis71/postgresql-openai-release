-- Only the English source is attached to the example foreign tables.
INSERT INTO ai.structured_document (id, source, title, content) VALUES
(201, 'invoice_demo_en', 'Invoice No. 001', $doc$Invoice No. 001
Delivery date: 2026-12-01
Sheet steel — 120 kg
Copper — 35 kg$doc$),
(202, 'invoice_demo_en', 'Invoice No. 002', $doc$Invoice No. 002
Delivery date: 2026-12-03
Aluminum — 80 kg
Sheet steel — 50 kg$doc$),
(101, 'invoice_demo_ru', 'Накладная НК-001', $doc$Накладная № НК-001
Дата поставки: 01.12.2026
Сталь листовая — 120 кг
Медь — 35 кг$doc$),
(102, 'invoice_demo_ru', 'Накладная НК-002', $doc$Накладная № НК-002
Дата поставки: 03.12.2026
Алюминий — 80 кг
Сталь листовая — 50 кг$doc$);
