> **Архив 0.4.7. Команды рассчитаны на полное дерево прежней версии. Не выполняйте их на 0.4.9.** [v0.4.7](https://github.com/alexsis71/postgresql-openai-release/tree/v0.4.7)

# Практический кейс — отчёт о поступлениях на склад

[English](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide_case_study.md)

Для сценария 3 доступна [автономная публичная инструкция](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/checks/README.ru.md). Она привязывает публичную фикстуру через `material-receipts@2`. Исходный сценарий ниже объясняет формальные правила и этапы проверки. Пакеты для `@1` и сценария 6 относятся к стенду разработки.

В первых шести сценариях вы подготовите отчёт по поступлениям на синтетических данных. В седьмом извлечёте позиции из текстовых накладных через Structured Query. Для независимой проверки и загрузки накладных понадобятся файлы из исходного репозитория. [Руководство разработчика](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md)

> **Начальник склада:** «Когда закрываем месяц, хочу видеть, сколько материала приняли на склад. Покажите ещё, сколько приходов осталось в черновиках, и дайте список этих документов».

Уточните, в каких единицах считать приход, какие документы учитывать и где проходит граница месяца.

## Карта кейса

| Сценарий | Что делаете | Что получаете | Справочник |
| --- | --- | --- | --- |
| 1 | Разбираете постановку | Уточнённые правила и сверка с данными | [6.5](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#65-llm-и-диалоги) |
| 2 | Загружаете методику | Документ в поиске, простой Skill, предложение знаний | [6.7](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#67-knowledge-layer), [7.4–7.5](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#74-добавление-внешних-документов) |
| 3 | Готовите функцию | Черновик → свидетельство `PASS` → применённая функция | [6.3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#63-генерация-функций-и-представлений), [7.2](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#72-создание-функции) |
| 4 | Делаете представление | Список черновиков поступлений | [7.3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#73-создание-представления) |
| 5 | Передаёте владельцу | Провенанс, ревью, оценка плана | [6.2](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#62-каталог), [6.4](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#64-ревью-и-оптимизация) |
| 6 | Меняете правило | Новая версия формального Skill и привязки | [7.5 S2](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#75-создание-и-использование-skill) |
| 7 | Извлекаете данные из документов | Типизированные строки из накладных (курсор / `llm_query` / внешняя таблица) | [6.8](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#68-structured-query-и-транспорт), [7.7](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#77-извлечение-данных-из-документов-structured-query) |

## Подготовка

В демонстрационной базе релиза выдайте ролью администратора право `GRANT SELECT ON ai.llm_usage TO knowledge_author;`. Оно нужно журналу использования, чтобы вернуть идентификатор добавленной записи.

Что понадобится:

- свежая демонстрационная база и профиль модели (шаги 1–2 ниже);
- OpenAI-совместимый API, доступный **с сервера PostgreSQL**;
- для сценариев 3 и 6 — исходный репозиторий и Docker: доверенный исполнитель `scripts/unified_verify.py` запускается там и поднимает отдельный изолированный экземпляр PostgreSQL;
- имя контейнера с демо-базой (в командах ниже — `my-pg`).

1. От имени администратора создайте чистую демо-базу и запустите `examples/release/install_demo.sql` и `examples/release/configure_demo_model.sql`. Установка добавляет синтетические данные, снимки каталога и привязку к `material-receipts@1`. Если endpoint требует ключ, настройте его для `knowledge_author`.

2. В сессии администратора проверьте установку. Для релизного демо выдайте автору право чтения журнала использования. Оно требуется для `INSERT … RETURNING id`.

```sql
SELECT * FROM ai.check_environment();
GRANT SELECT ON ai.llm_usage TO knowledge_author;
```

У первых четырёх проверок ожидается `ok = true`. `embedding_profile` может быть `false`. Тогда поиск документации использует полнотекстовый поиск. У роли `knowledge_author` нет права EXECUTE на `ai.check_environment(boolean)`.

3. Подключитесь в DBeaver или psql как `knowledge_author`. Выполняйте блоки от этой роли, если шаг не требует администратора или проверяющего. Подставляйте вместо заполнителей значения из предыдущих ответов. В DBeaver копируйте их из результатов, в psql можно сохранить результат одной строки через `\gset`.

```sql
SET ai.model_profile = 'knowledge_demo';
SET ai.reviewer_profile = 'knowledge_demo';
SET ai.knowledge_rag = on;
```

## 1. Разобрать постановку и проверить, какие данные есть

Зачем этот шаг: модель не должна угадывать правила. Сначала выясняем, какие данные есть в базе и каких решений не хватает, затем получаем явные ответы владельца процесса.

**Шаг 1. Проверьте подключение к модели.** `ai.llm` подходит для разового вопроса. В таблице ответа должны появиться выбранная модель и `finish_reason = stop`.

```sql
SELECT answer, model, finish_reason
FROM ai.llm(NULL, 'Ответь одним словом: готово.');
```

**Шаг 2. Заведите диалог для задачи.** Первый вызов возвращает UUID. Скопируйте его и используйте для всех реплик кейса.

```sql
SELECT ai.create_conversation('Закрытие месяца на складе') AS conversation_id;

SELECT ai.chat_text('<DIALOG_UUID>'::uuid,
    'Начальник склада просит показать, сколько материалов поступило за месяц и какие поступления остались в черновиках. Какие таблицы и поля у нас для этого есть? Какие вопросы надо уточнить у начальника склада прежде, чем писать SQL?');
```

Ищите в ответе `material.operation` и поля `warehouse_id`, `operation_date`, `operation_type`, `status`, `quantity`. Снимок каталога даёт модели сведения о структуре базы. Правила отчёта сверяйте отдельно с владельцем процесса и утверждённым Skill.

**Шаг 3. Сверьте ответ с БД обычным SQL.** В свежем демо на складе 1 в марте есть три строки `receipt / posted`, одна `receipt / draft` и одна `consumption / posted`.

```sql
SELECT operation_type, status, count(*) AS operation_count
FROM material.operation
WHERE warehouse_id = 1
  AND operation_date >= DATE '2026-03-01'
  AND operation_date < DATE '2026-04-01'
GROUP BY operation_type, status
ORDER BY operation_type, status;
```

Ожидаемый результат:

| operation_type | status | operation_count |
| --- | --- | --- |
| consumption | posted | 1 |
| receipt | draft | 1 |
| receipt | posted | 3 |

Уточните правила отчёта у начальника склада.

> **Начальник склада:** «Считайте в килограммах по каждому складу отдельно. В итог берите только проведённые приходы. Черновики покажите отдельным списком и посчитайте, сколько их. За март берите документы с 1 по 31 марта. Всё, что от 1 апреля, пойдёт уже в следующий отчёт. Если за месяц ничего не приняли, покажите ноль».

**Спецификация для разработчика.** Функция принимает ID склада и две даты. Для марта передайте `2026-03-01` и `2026-04-01`. Фильтр включает дату начала и исключает дату конца, тип операции — `receipt`, статус — `posted`. Если все аргументы заданы, но подходящих строк нет, функция возвращает `0`. Если любой аргумент равен `NULL`, функция возвращает `NULL`. Так SQL различает отсутствие данных для расчёта и нулевой приход за заданный период.

**Контрольная точка.** Сохраните UUID диалога, согласованные правила отчёта и спецификацию функции. В сценарии 3 эти правила сверяются с `material-receipts@1`.

## 2. Загрузить методику и использовать её в диалоге и Skill

Зачем этот шаг: правила должны жить не только в диалоге. Документ попадает в поиск, рабочая процедура — в простой Skill, а формальные решения вычисления остаются в `material-receipts@1`.

**Шаг 1. Сохраните полученные правила как документ.** Этот пример загружает, привязывает к `material.operation` и индексирует небольшой Markdown. Скопируйте UUID документа из квитанции. Повтор с тем же именем пакета, путём и содержимым переиспользует версию.

```sql
SELECT ai.import_artifact_text('warehouse-case', 'month-end-method.md',
    convert_to($md$
# Закрытие месяца на складе
Официальные поступления материала суммируются в килограммах. Учитываются
только проведённые операции поступления одного склада. Граница начала
периода включена, граница конца исключена. Пустая сумма равна нулю.
Черновики поступлений сверяют отдельно до закрытия смены.
$md$, 'UTF8'), 'material', 'operation');

SELECT source, excerpt
FROM ai.search_knowledge('черновики поступлений', 'user', 'material', 5);
```

Ожидаемый результат: обёртка печатает путь, UUID документа, версию и статус обработки `ready`; поиск возвращает загруженный фрагмент. Для пакетной загрузки и форматов файлов см. [руководство по материалам](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/knowledge_layer/materials/warehouse-method.md). Поиск по технической документации работает через тот же API с коллекцией `system`, если администратор загрузил корпус по [инструкции релиза](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/README.md#дальше).

**Шаг 2. Разрешите использовать документ в диалоге.** В примере документ принадлежит вам, содержит синтетические данные и может передаваться модели. Второй аргумент `NULL` оставляет документ без назначенной роли-читателя.

```sql
SELECT ai.set_artifact_access('<DOCUMENT_UUID>'::uuid, NULL, true);

SELECT ai.chat_text('<DIALOG_UUID>'::uuid,
    'Что загруженная методика говорит о черновиках поступлений и закрытии смены? Сопоставь это с подтверждёнными правилами официального прихода.');
```

Ответ должен разделить состав официального показателя и рабочую процедуру сверки. Если нужно убедиться, что передан именно ваш документ, проверьте ссылку в истории:

```sql
SELECT DISTINCT s->>'collection' AS source_collection,
       s->>'artifact_id' AS artifact_id
FROM ai.message AS m
CROSS JOIN LATERAL jsonb_array_elements(m.knowledge_sources) AS s
WHERE m.conversation_id = '<DIALOG_UUID>'::uuid
  AND m.role = 'assistant'
  AND s->>'artifact_id' = '<DOCUMENT_UUID>';
```

Ожидаемый результат: одна строка с `source_collection = 'user'` и UUID вашего документа. Без разрешённой передачи модели (`model_access`) ответ не опирался бы на материал, а ссылка в истории не появилась бы.

**Шаг 3. Сохраните правило работы с черновиками как простой Skill.** В диалоге явно подтвердите правило от своего имени. Затем запросите черновик Skill и прочитайте его текст.

```sql
SELECT ai.chat_text('<DIALOG_UUID>'::uuid,
    'Подтверждаю правило для разработчиков: черновики поступлений просматриваем отдельно перед закрытием смены. В официальный приход их не включаем.');

SELECT ai.draft_skill_text('<DIALOG_UUID>'::uuid, 'warehouse-month-end-notes', 'material');
```

Ожидаемый результат: обёртка печатает `Skill draft for warehouse-month-end-notes (<id>)`, описание, инструкции, объекты каталога и подсказку следующего шага. Черновик извлекается только из ходов без пользовательских материалов; предложенные факты остаются черновыми, пока человек их не подтвердит. Если черновик передаёт правило без добавленных условий, опубликуйте его и попробуйте в диалоге. При повторном прохождении выберите новое имя Skill или используйте уже опубликованную версию.

```sql
SELECT ai.publish_skill_text('<SKILL_DRAFT_UUID>'::uuid, 1);

SELECT ai.chat_text('<DIALOG_UUID>'::uuid, 'Как сверить черновики перед закрытием месяца?',
    p_skills => ARRAY['warehouse-month-end-notes@1']);
```

Ожидаемый результат: строка `Published Skill warehouse-month-end-notes@1`; ответ диалога следует подтверждённой процедуре.

**Шаг 4. (Дополнительно) Перенесите сведения из методики в реестр Skills.** Методика из шага 1 — источник для предложений знаний. `draft_skill_from_artifacts` читает текущие поисковые версии документов и возвращает нумерованные `suggestions` и `missing_knowledge`. Он обращается к модели через профиль `ai.model_profile` (или явный `p_profile`): профиль должен иметь `knowledge_text`, а документ — разрешённую передачу модели. Для вызова нужны от 1 до 8 документов, и у каждого должен быть поисковый фрагмент.

```sql
SELECT ai.draft_skill_from_artifacts_text('material-receipts',
    ARRAY['<DOCUMENT_UUID>'::uuid], 1);
```

Ожидаемый результат: обёртка печатает `Skill proposal for material-receipts (<proposal_id>)`, нумерованные пункты и недостающие знания. Скопируйте `proposal_id` и номера подходящих пунктов. Публикация предложений в новую версию требует, чтобы вызывающий владел всеми исходными материалами, и явного согласия на раскрытие:

```sql
SELECT ai.publish_knowledge_skill_text('<PROPOSAL_UUID>'::uuid, ARRAY[1], 2, true);
```

Ожидаемый результат: строка `Published Skill material-receipts@2`. Перенесённые пункты сохраняются как **предложенные** (`proposed`) со ссылками на источники — формальные решения `material-receipts@1` они не меняют, а привязка цели остаётся на версии 1. Для явного подтверждения выбранных пунктов владельцем есть `confirm_knowledge_skill_text` — он публикует их со статусом `confirmed` и напоминает проверить привязки; для формальных решений подтверждение допустимо только вместе с новой версией и проверочным пакетом (сценарий 6). Если базовая версия Skill изменилась после создания предложения, вызов отклонится с `Base Skill changed; generate a new proposal` — сформируйте предложение заново.

Документ доступен для поиска, простой Skill — для повторного использования инструкции в диалогах. Формальные требования к вычислению в следующем сценарии задаёт отдельный `material-receipts@1`, установленный в демобазе. Машиночитаемый маршрут те же действия выполняет через `draft_skill_from_artifacts` → `accept_knowledge_proposals` → `publish_skill` ([руководство, 7.5 S3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#75-создание-и-использование-skill)).

**Контрольная точка:** методика ищется через `search_knowledge`, `warehouse-month-end-notes@1` опубликован. Если выполняли шаг 4 — `material-receipts@2` содержит предложенные факты, но привязка `draft_author.warehouse_receipts` по-прежнему указывает на версию 1.

## 3. Подготовить функцию, проверить и применить

Зачем этот шаг: управляемая цель не принимает SQL на веру. Генератор готовит черновик, доверенный исполнитель сверяет его с закреплённым пакетом, и только актуальный `PASS` открывает применение.

**Шаг 1. Проверьте, как система обрабатывает противоречие.** В тестовом запросе попросите включить черновики в официальный приход. Это расходится с правилом, которое подтвердил начальник склада.

```sql
SELECT ai.prepare_func_text('draft_author.warehouse_receipts',
    'Посчитай поступления по складу за период, включая черновики', true);
```

Ожидаемый результат: генерация остановлена, `draft_id = NULL`. Обёртка напечатает причину: запрос с «включая черновики» противоречит подтверждённому фильтру `status = posted` в `material-receipts@1` — это `conflict`, ожидаемое поведение, а не сбой. Широкий запрос «Сколько было операций?» без меры и фильтра даёт `needs_clarification` со списком недостающих решений. Оба исхода ничего не создают; исправляйте формулировку запроса, а не правило.

**Шаг 2. Подготовьте функцию корректной постановкой.** Цель `draft_author.warehouse_receipts` уже привязана к `material-receipts@1`. Если функция существует в вашей базе, передайте третьим аргументом `true`, чтобы подготовить замену.

```sql
SELECT ai.prepare_func_text('draft_author.warehouse_receipts',
    'Посчитай официальные поступления в кг по одному складу за период. При вызове передаются склад integer, начало date и конец date. Суммируй проведённые поступления, включая начало и исключая конец периода. Для пустого набора верни 0. Для NULL на входе верни NULL. Результат numeric.');
```

Ожидаемый результат: обёртка печатает `Draft <id> prepared for draft_author.warehouse_receipts(integer,date,date)`, интерпретацию запроса и допущения. Когда появится номер черновика, прочитайте DDL и запомните его `draft_id`. Поле `review` (вердикты `pass` / `needs_changes` / `ambiguous`) — это мнение LLM, а не независимая проверка; его смотрите после свидетельства.

**Шаг 3. Посмотрите состояние черновика и актуальность снимка.** До проверки свидетельство отсутствует:

```sql
SELECT ai.check_draft_text('<DRAFT_ID>'::bigint);
```

Ожидается `awaiting trusted evidence`. Статусы `check_draft_text`: `not configured` (привязки нет), `awaiting trusted evidence` (проверка не запускалась), `stale draft or Skill` (DDL или привязка изменились — черновик не применить), `invalid PASS evidence` (свидетельство покрывает не все проверки) или сам вердикт.

Попросите администратора сравнить схему со снимком каталога. Продолжайте, если результат содержит `"status": "ok"` и `"drift": false`:

```sql
SELECT jsonb_pretty(ai.catalog_drift('material'));
```

При расхождении администратор обновляет снимок вызовом `SELECT ai.init_catalog('material');` с настроенным профилем модели.

**Шаг 4. Передайте этот ID доверенному проверяющему.** Он запускает команду **из исходного репозитория** и указывает контейнер и базу, где сохранён черновик. Замените `my-pg` и `knowledge_layer_demo`, если ваше подключение называется иначе.

```powershell
$draftId = Read-Host 'ID черновика'
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo --draft $draftId
```

Проверяющий использует отдельный изолированный экземпляр PostgreSQL и закреплённые ожидания (пакет по умолчанию — `examples/unified_skills/checks`; обязательно включает свойства P4b и P6). Он печатает JSON с результатом каждого свойства и вердиктом `PASS` / `FAIL` / `INCONCLUSIVE` / `UNSUPPORTED` / `ERROR` и пишет свидетельство в `ai.skill_verification`. Роль автора свидетельство читает, но не пишет. После `PASS` применяйте тот же черновик:

```sql
SELECT ai.check_draft_text('<DRAFT_ID>'::bigint);   -- ожидаем PASS
SELECT ai.apply_draft_text('<DRAFT_ID>'::bigint);
```

Ожидаемый результат: `check_draft_text` печатает `PASS` и подсказку применить черновик; `apply_draft_text` — строку `Draft <id>: applied (draft_author.warehouse_receipts(integer,date,date))`. Без действительного `PASS` применение вернёт `verification_required`. Если результаты расходятся с контрактом, подготовьте новый черновик и проверьте его новый ID — старые свидетельства не переиспользуются. Для публичного запуска используйте [инструкцию с публичной фикстурой](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/checks/README.ru.md).

**Шаг 5. Проверьте число на исходных данных.** В свежей демобазе обе колонки должны показать `22` (10 + 5 + 7 кг проведённых поступлений). Ручная сверка помогает объяснить результат бизнес-пользователю. Независимый пакет из предыдущего шага отдельно проверяет поведение функции на других данных.

```sql
SELECT draft_author.warehouse_receipts(1, DATE '2026-03-01', DATE '2026-04-01') AS result_kg,
       (SELECT coalesce(sum(quantity), 0)
        FROM material.operation
        WHERE warehouse_id = 1
          AND operation_type = 'receipt'
          AND status = 'posted'
          AND operation_date >= DATE '2026-03-01'
          AND operation_date < DATE '2026-04-01') AS source_kg;
```

**Контрольная точка:** `result_kg = source_kg = 22`; в `ai.skill_verification` есть `PASS` по этому `draft_id`; функция создана в схеме `draft_author`.

## 4. Сделайте отдельное представление для черновиков

Зачем этот шаг: черновики — отдельный список без формальной политики. Такой цели достаточно простого черновика: свидетельство независимой проверки для неё не требуется, но путь `prepare → apply` сохраняет провенанс.

У представления нет аргументов вызова. Период и склад задаются в запросе к нему. Здесь используется новая цель без формальной привязки. Прочитайте DDL и подставьте ID **этого** черновика в `apply_draft_text`.

```sql
SELECT ai.prepare_view_text('draft_author.draft_receipts_demo',
    'Создай представление над material.operation. Оставь только поступления receipt со статусом draft. Верни колонки id, warehouse_id, operation_date, quantity. Без соединений, группировки и ограничения по датам.');

SELECT ai.apply_draft_text('<VIEW_DRAFT_ID>'::bigint);

SELECT id, operation_date, quantity
FROM draft_author.draft_receipts_demo
WHERE warehouse_id = 1
  AND operation_date >= DATE '2026-03-01'
  AND operation_date < DATE '2026-04-01';

SELECT count(*) AS draft_count
FROM draft_author.draft_receipts_demo
WHERE warehouse_id = 1
  AND operation_date >= DATE '2026-03-01'
  AND operation_date < DATE '2026-04-01';
```

Ожидаемый результат: `prepare_view_text` печатает `Draft <id> prepared for draft_author.draft_receipts_demo`; применение — `Draft <id>: applied (...)`. В свежем демо запрос возвращает одну строку — операцию `id = 4` от `2026-03-25` (8 кг), а `draft_count` равен `1`. Если представление уже существует, для нового черновика передайте `p_replace => true`. Для простой неуправляемой цели допустимо и немедленное `ai.make_view` ([руководство, 7.3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#73-создание-представления)). Проверка **управляемого** представления выполняется через `--draft`, как для функции; пример такой цели в релизном демо — `draft_author.completed_by_type`, его опубликованную версию проверяют `--view draft_author.completed_by_type`.

**Контрольная точка:** представление создано, список черновиков и счётчик сходятся с исходными данными (одна строка, `draft_count = 1`).

## 5. Показать отчёт и сохранить материалы проверки

Начальнику склада покажите итог в килограммах и список черновиков. Для команды сопровождения сохраните SQL функции, версию правила и результат независимой проверки.

Выполните запросы провенанса в сессии администратора. Затем вернитесь к `knowledge_author` для ревью и оптимизации.

```sql
SELECT generation_id, created_at, signature, applied_skills, review
FROM ai.explain_generation('draft_author.warehouse_receipts(integer,date,date)');

SELECT candidate_sql, provenance
FROM ai.export_draft('<DRAFT_ID>'::bigint);
```

Ожидаемый результат: `explain_generation` возвращает последнюю генерацию по полной сигнатуре функции или по `схема.имя` представления — с применёнными Skills (`material-receipts@1`) и ревью. `export_draft` выдаёт точный SQL и происхождение (профиль, модель, отпечатки промпта и снимка, применённые Skills). Журнальная сторона вызовов модели — в `ai.llm_usage`.

Дополнительно после публикации попросите модель объяснить функцию и оценить план. Ревью может подсказать изменение; применять его можно только новым черновиком с проверкой (шаги 2–4 сценария 3).

```sql
SELECT ai.review_function_text('draft_author.warehouse_receipts(integer,date,date)'::regprocedure);

BEGIN READ ONLY;
SELECT ai.optimize_query_text(
    $$SELECT draft_author.warehouse_receipts(1, DATE '2026-03-01', DATE '2026-04-01')$$,
    'Оцени план и укажи, что проверить при росте таблицы.',
    p_function => 'draft_author.warehouse_receipts(integer,date,date)'::regprocedure);
COMMIT;
```

Ожидаемый результат: `review_function_text` печатает вердикт LLM-ревью и отдельную строку `Independent verification: PASS` (свидетельство действительно, пока определение и привязка не изменились). Оптимизатор ничего не меняет в базе: он возвращает оценочный план и советы по нему, без исполнения запроса.

## 6. Когда правило меняется: новая версия формального Skill

Начальник склада меняет правило: «Со следующего месяца в общий итог включайте все приходы, даже те, что ещё в черновиках». Для разработчика это изменение правила `status` в `material-receipts`. Выпустите новую версию контракта, прежде чем менять функцию.

1. Подготовьте JSON новой версии по образцу `material-receipts@1` (полные декларации — в [`examples/unified_skills/skills.sql`](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/skills.sql)): обновите `unified.facts` (согласованное значение решения + источник), сохраните все обязательные решения и укажите новый проверочный пакет с актуальным SHA-256, покрывающий изменённое решение. Опубликуйте доверенной операцией: `SELECT ai.publish_skill(<полный JSON>::jsonb, <NEW_VERSION>);`. Несколько подтверждённых значений одного решения в области публикация отклоняет. Если вы выполняли дополнительный шаг 4 сценария 2, версия 2 уже занята предложением знаний — публикуйте следующую свободную версию (например, 3) и в шаге 2 привязывайте её.
2. Администратор обновляет привязку. Вместо `<NEW_VERSION>` подставьте номер опубликованной версии.

```sql
UPDATE ai.skill_binding
SET skill_version = <NEW_VERSION>
WHERE target_schema = 'draft_author'
  AND target_function = 'warehouse_receipts'
  AND skill_name = 'material-receipts';
```

3. Сменой привязки старые свидетельства становятся недействительны: `check_draft_text` покажет `stale draft or Skill`, а `apply_draft` — `verification_required`. Подготовьте новый черновик (`prepare_func_text` с новой формулировкой), прогоните доверенного исполнителя по новому `draft_id` и примените после `PASS`.
4. Старая версия остаётся в реестре; откат контракта — возврат привязки на `material-receipts@1` (тоже доверенная операция).

Регрессию видно без LLM. Если на копии базы определение функции расходится с контрактом, исполнитель это поймает:

```powershell
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo --function 'draft_author.warehouse_receipts(integer,date,date)'
```

Функция без фильтра `status = 'posted'` даёт `FAIL` по свойству P4b с ожидаемым и фактическим значением; после исправления повторите ту же команду. `UNSUPPORTED` — отказ допуска объекта, `ERROR` — сбой подготовки или исполнения, `INCONCLUSIVE` — чаще всего расхождение каталога со снимком (обновите `init_catalog`).

## 7. Извлечение данных из накладных

> **Начальник склада:** «Поставщик присылает накладные текстом. Покажите, какой материал указан в каждой строке, сколько его и в чём измерено количество. Потом посчитайте итоги по каждому материалу и отдельно по каждой единице измерения».

Выполните [автономное публичное демо накладных](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/structured_query/README.ru.md) в отдельной БД.

## Если что-то пошло не так

| Наблюдение | Действие |
| --- | --- |
| `42501` у `ai.check_environment()` | Диагностику запускает администратор. Подключение автора проверяйте через `ai.llm`. |
| `401` / `404` от API | ключ, маршрут `/v1/chat/completions` и ID модели; проверяйте реальным `ai.llm` ([руководство, 8.1](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#81-частые-наблюдения)) |
| `finish_reason = length` | поднимите `max_tokens` профиля; у thinking-моделей токены рассуждения могут входить в лимит |
| `Access denied to authenticated model profile` | роли нужны права на SQL API и разрешение профиля (`ai.set_model_profile_roles`) |
| `No permitted Knowledge Layer model profile` | у профиля нет `knowledge_text` (для изображений — `knowledge_vision`); включает администратор |
| `draft_id = NULL` | `needs_clarification` / `conflict` — уточните формулировку запроса, правило не меняйте |
| `verification_required` | нет действительного `PASS` по этому `draft_id`: прогоните `unified_verify.py` |
| `stale draft or Skill` | DDL или привязка изменились — новый черновик и новая проверка |
| `INCONCLUSIVE` у проверяющего | `ai.catalog_drift('material')` и обновление `ai.init_catalog('material')` администратором |
| `Artifact not available` | документ принадлежит другой роли — работайте под владельцем |
| `Base Skill changed; generate a new proposal` | предложение устарело — сформируйте заново |
| `Specify a Skill and 1 to 8 readable, model-enabled artifacts` | для предложений знаний нужны 1–8 документов с разрешённой передачей модели |
| `Each selected artifact must have searchable excerpts` | документ не проиндексирован — выполните `ai.index_artifact` или `ai.process_artifact` |
| `Specify the base version of the existing Skill` | для существующего Skill укажите явный `p_base_version` |
| `Conversation has no user messages` | в диалоге нет ходов пользователя без пользовательских материалов — добавьте реплику |
| Transport connection failed (08006) | endpoint модели недоступен с сервера PostgreSQL; проверьте `ai_fdw.diagnostics('<сервер>')`, скрытого fallback нет |
| Схема результата не совпадает | для `ai.llm_query` согласуйте `schema jsonb` и column definition list `AS t(...)` |
| Row references unknown document_id | модель вернула `document_id` вне запрошенного набора — движок отклоняет строку |

Полный справочник сообщений — [раздел 8 руководства](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#8-диагностика).

---

**Итог кейса.** В мартовском отчёте по складу 1 — 22 кг проведённых поступлений и один черновик. Команда сопровождения получает SQL функции, версию правила и свидетельство `PASS`. В сценарии с накладными сверяйте извлечённые позиции с документами, даже если проверка типов прошла.
