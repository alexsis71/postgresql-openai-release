# Инструкция разработчика — postgresql_openai 0.4.6

[English](../developer_guide.md)

Команды SQL одинаковы в обеих версиях. Примеры накладных в `demo/` и скрипты доверенной проверки в `scripts/` находятся в исходном репозитории.

Руководство для разработчика: как установить расширение, подключить модель, загрузить документы, выпустить Skill, безопасно создавать SQL-объекты и извлекать структурированные данные из документов. Все сигнатуры сверены с `sql/install_*.sql` версии 0.4.6. Начиная с 0.3.x все обращения к внешним API моделей идут через единый транспорт `ai_fdw` 0.2.0 (FOREIGN SERVER + USER MAPPING); прямые HTTP-вызовы из `postgresql_openai` удалены. HTTP-егресс выполняет контролируемый libcurl-путь в `ai_fdw.so` (редиректы отклоняются), поэтому **`ai_fdw.so` обязателен для транспорта**.

Смежные документы: [архитектура интеграции](structured_query.md) · [установка релиза](README.md) · [Knowledge Layer](README.md#дальше) · [Unified Skills](../../examples/unified_skills/skills.sql) · [работа в psql и DBeaver](developer_guide_case_study.md).

Транспорт и извлечение данных: [архитектура ai_fdw](security_model.md) · [Structured Query Engine](structured_query.md) · [семантические внешние таблицы](structured_query.md) · [модель безопасности](security_model.md) · [руководство по миграции](migration_guide.md).

[Практический кейс от запроса бизнеса до проверенного SQL](developer_guide_case_study.md)

## 1. Что делает расширение

`postgresql_openai` — расширение PostgreSQL 17. Оно даёт SQL-доступ к OpenAI-совместимому API и надстраивает над ним контур семантических контрактов. Проще говоря: модель отвечает и генерирует SQL внутри базы, а правила предметной области и независимая проверка ограничивают, что можно применить. Начиная с 0.4.x расширение также извлекает структурированные данные из неструктурированных документов: модель интерпретирует поручение, а PostgreSQL типизирует, вычисляет и независимо проверяет результат.

Возможности:

- **Единый транспорт `ai_fdw`** — все обращения к API моделей (complete / models / embeddings / diagnostics) централизованы в отдельном расширении `ai_fdw` через libcurl. `pgsql-http` остаётся зависимостью совместимости. Подключение задаётся FOREIGN SERVER, учётные данные — USER MAPPING эффективной роли со ссылкой на защищённое хранилище секретов. `postgresql_openai` зависит от `ai_fdw`, прямых HTTP-вызовов в нём нет. См. [архитектуру ai_fdw](security_model.md).
- **LLM-клиент** (`ai.llm`, `ai.chat`) — генерация ответов через единый транспорт.
- **Каталог и снимки** — модель видит только разрешённый контекст схемы (`ai.catalog_snapshot`).
- **Генерация SQL-объектов** — `make_func`/`make_view` создают объект сразу; `prepare_func`/`prepare_view` готовят черновик, который применяется только после независимой проверки.
- **Structured Query** — извлечение таблиц из документов: `ai.llm_query_cursor` (динамическая схема), `ai.llm_query` (типизированный `SETOF record` для SELECT/JOIN) и семантические внешние таблицы. Общий движок валидирует и типизирует строки на стороне PostgreSQL; журнал — `ai.llm_query_run`. См. [Structured Query Engine](structured_query.md).
- **Unified Skills** — реестр предметных правил (`ai.skill`), привязки к целям (`ai.skill_binding`) и свидетельства независимой проверки (`ai.skill_verification`). Skills используются и при извлечении данных (правила интерпретации источника).
- **Knowledge Layer** — внешние документы (артефакты), полнотекстовый поиск и предложения знаний (`ai.artifact*`, `ai.knowledge_chunk`, `ai.knowledge_proposal`).
- **PostgreSQL RAG** — корпус официальной документации PostgreSQL для генерации и оптимизации (`ai.postgres_doc_chunk`, `ai.doc_embedding_profile`).

### 1.1 Два пути генерации

Главная идея расширения — разделить свободное творчество и управляемые изменения.

| Путь | Когда использовать | Что происходит |
| --- | --- | --- |
| Прямой (`make_*`) | Цель без формальной политики: демонстрационные объекты, разовые задачи | Модель генерирует SQL, объект создаётся сразу |
| Управляемый (`prepare_*` → проверка → `apply_draft`) | Цель с формальным Skill: боевые функции и представления | Черновик сохраняется, доверенный исполнитель проверяет его, применение требует актуального `PASS` |

Управляемый путь выглядит так:

```text
запрос → prepare_func/prepare_view → черновик (draft_id)
       → scripts/unified_verify.py --draft <id> → свидетельство PASS
       → apply_draft(<id>) → готовый объект
```

Предметный факт может быть **предложенным** (`proposed`) или **подтверждённым** (`confirmed`). Решения формального контракта дополнительно закреплены независимым проверочным пакетом. При изменении такого решения опубликуйте новую версию Skill с подходящим пакетом и переключите привязку — старая версия останется в реестре.

### 1.2 Разграничение маршрутов обработки

Генерация SQL и извлечение данных из документов — разные маршруты. Не смешивайте их: если исходные структурированные данные уже есть в PostgreSQL, не передавайте их модели для вычислений, которые выполняются средствами SQL. Модель отвечает за понимание и интерпретацию; PostgreSQL — за типизацию, вычисления, доступ и независимую проверку.

| Запрос пользователя | Маршрут |
| --- | --- |
| Рассчитать поступление материалов по данным БД | `ai.prepare_view` / `ai.prepare_func` + независимая проверка SQL |
| Создать функцию расчёта | `ai.prepare_func` / `ai.make_func` |
| Проверить существующую функцию | `ai.review_function` |
| Получить объяснение предметной области | `ai.chat` + Knowledge + Skills |
| Извлечь позиции из текстовых накладных (разово, схема неизвестна) | `ai.llm_query_cursor` |
| Извлечь позиции для последующего JOIN / агрегации (схема известна) | `ai.llm_query` |
| Регулярно обращаться к внешним документам как к таблице | семантическая FOREIGN TABLE |
| Получить доступные модели | FDW `/models` (`ai.available_models`) |

Управляемый путь генерации SQL (`prepare_*` → проверка → `apply_draft`) описан в 1.1 и сценариях 7.2–7.3. Извлечение данных из документов — раздел 6.8 и сценарий 7.7; оно не создаёт SQL-объектов и не требует свидетельства `unified_verify.py`, но проходит структурную валидацию и типизацию на стороне PostgreSQL.

### 1.3 Как читать руководство

| Задача | Раздел |
| --- | --- |
| Установить и сделать первый вызов | 2. Быстрый старт |
| Разобраться в терминах | 3. Основные понятия |
| Настроить профили, GUC, демо | 4. Установка и настройка |
| Посмотреть таблицы схемы `ai` | 5. Служебные объекты |
| Найти сигнатуру функции | 6. Справочник API |
| Извлечь данные из документов | 6.8 Structured Query, 7.7 |
| Пройти сценарий пошагово | 7. Пошаговые сценарии |
| Понять ошибку | 8. Диагностика |
| Запустить проверку или сборку | 9. Скрипты разработчика |

## 2. Быстрый старт

Минимальный путь от чистой базы до первого ответа модели. Шаги 1–4 выполняет администратор, шаг 5 — рабочая роль.

**Шаг 1. Установите расширения.** На сервере нужен `pgsql-http` для той же версии PostgreSQL. Скопируйте `ai_fdw.control`, `postgresql_openai.control` и версионные SQL из пакетов сборки в `$(pg_config --sharedir)/extension`, затем в целевой базе (порядок важен: транспорт первым):

```sql
CREATE EXTENSION ai_fdw CASCADE;        -- тянет http (pgsql-http)
CREATE EXTENSION postgresql_openai;     -- требует ai_fdw
SELECT extname, extversion FROM pg_extension
WHERE extname IN ('ai_fdw', 'postgresql_openai') ORDER BY extname;
```

Ожидаемый результат: `ai_fdw 0.2.0` и `postgresql_openai 0.4.6`. Обновление существующей установки — `ALTER EXTENSION postgresql_openai UPDATE TO '0.4.6';` (сначала резервная копия); профили без `server_name` автоматически прикрепляются к FOREIGN SERVER. Подробности — в [инструкции установки](README.md) и [руководстве по миграции](migration_guide.md). **Соберите и установите `ai_fdw.so`** (`make -C c && make -C c install`, PGXS + libcurl-dev) до `CREATE EXTENSION ai_fdw`: HTTP-транспорт и FDW Handler живут в этой библиотеке; без неё установка ai_fdw завершается отказом до выхода в сеть.

**Шаг 2. Разверните демонстрационную базу** (из корня релизного репозитория):

```text
createdb knowledge_layer_demo
psql -d knowledge_layer_demo -f examples/release/install_demo.sql
psql -d knowledge_layer_demo -f examples/release/check_demo.sql
```

`install_demo.sql` создаёт схемы `material`, `service`, `reporting`, `draft_author`, синтетические данные, демонстрационные Skills и снимки каталога. `check_demo.sql` проверяет установку без обращения к модели и откатывает временные записи.

**Шаг 3. Подключите модель.** Адрес API должен быть доступен **серверу PostgreSQL**, а не вашему клиенту:

```text
psql -d knowledge_layer_demo -v model_base_url="http://MODEL_HOST:8000/v1" -v model_id="MODEL_ID" -f examples/release/configure_demo_model.sql
```

Скрипт регистрирует профиль `knowledge_demo` и включает для него `knowledge_text` (доступ к пользовательским материалам). Для HTTPS-провайдера с ключом см. сценарий 7.1. Задайте пароль роли `knowledge_author` командой `\password knowledge_author` в psql, если подключаетесь по паролю.

**Шаг 4. Проверьте окружение:**

```sql
SELECT * FROM ai.check_environment();
```

Ожидаемый результат: пять строк (`http_available`, `http_installed`, `model_profiles`, `catalog_snapshots`, `embedding_profile`) с `ok = true` у первых четырёх. `embedding_profile` может быть `false` — тогда гибридный поиск документации работает как обычный полнотекстовый.

**Шаг 5. Сделайте первый вызов** в сессии `knowledge_author`:

```sql
SET ai.model_profile = 'knowledge_demo';
SELECT answer, model, finish_reason FROM ai.llm(NULL, 'Ответь одним словом: готово.');
```

Ожидаемый результат: одна строка с ответом модели, именем модели и `finish_reason = 'stop'`. Если ответ обрезан (`finish_reason = 'length'`) — см. раздел 8.

Дальше: диалоги и материалы — сценарии 7.4–7.5, генерация SQL — 7.2–7.3.

## 3. Основные понятия

Короткий словарь. Термины встречаются во всех разделах.

| Термин | Что это |
| --- | --- |
| Профиль модели | Запись в `ai.model_profile`: адрес API, ID модели, лимиты, опциональная ссылка `server_name` на FOREIGN SERVER транспорта. Сессия выбирает профиль через `SET ai.model_profile` или параметр `p_profile`/`profile` |
| Transport Core (`ai_fdw`) | Отдельное расширение единого транспорта: подключение, HTTP, авторизация, централизованная обработка ошибок. Не содержит прикладных промптов и Skills |
| FOREIGN SERVER | Конфигурация внешнего API в `ai_fdw` (`base_url`, таймауты, политика PUBLIC mapping). Профиль ссылается на сервер через `server_name` |
| USER MAPPING | Привязка эффективной роли к ссылке на секрет (`secret_ref`) в защищённом хранилище `ai_fdw.secret`. Выбирается по эффективной роли (корректно после `SET ROLE`/`RESET ROLE`) |
| Structured Query | Извлечение типизированных строк из документов через LLM: общий движок + три интерфейса (курсор, `SETOF record`, внешняя таблица). Валидация и типизация — на стороне PostgreSQL |
| Документ (`structured_document`) | Запись в `ai.structured_document` (`id`, `source`, `title`, `content`, `owner_oid`, `reader_oid`, `sha256`); RLS по владельцу/роли-читателю. Источник для Structured Query |
| Журнал запросов (`llm_query_run`) | Транзакционный журнал запусков Structured Query: схема, число строк, `executed_sql`, отпечатки промпта/ответа/источника, статус. Ключи и содержимое документов не пишутся |
| Семантическая внешняя таблица | FOREIGN TABLE с `resource 'structured_query'`: строки извлекаются моделью из фиксированного источника документов по правилам Skill |
| Каталог | Метаданные схемы (таблицы, колонки, типы), которые модель видит при генерации |
| Снимок каталога | Зафиксированная копия каталога (`ai.catalog_snapshot`). Создаётся `ai.init_catalog`. Нужен для Skills с `requires_snapshot` и для проверки расхождений |
| Skill | Опубликованная версия предметных правил: описание, инструкции, объекты каталога, примеры SQL. Имя в kebab-case, версия — целое число. Ссылка вида `name@version` |
| Формальный Skill (Unified) | Skill с полями `unified` и `verification`: обязательные решения, подтверждённые факты и ссылка на независимый проверочный пакет |
| Привязка | Запись в `ai.skill_binding`: какая версия Skill действует для схемы или конкретного объекта. Точная привязка приоритетнее схемной; на цель — один формальный Skill |
| Факт | Предметное решение в Skill. `proposed` — черновое предложение, `confirmed` — подтверждённое знание (максимум одно на решение в области) |
| Черновик | Запись в `ai.generation_draft`: сгенерированный SQL со статусом `prepared`. Применяется через `apply_draft`, отклоняется через `invalidated` |
| Независимая проверка | Доверенный исполнитель (`scripts/unified_verify.py`) сверяет черновик с проверочным пакетом и пишет свидетельство в `ai.skill_verification` |
| Свидетельство | Запись с `subject_sha256` (отпечаток DDL + политики), вердиктом и списком проверок. `PASS` действителен, только пока DDL и привязка не изменились |
| Управляемая цель | Объект, к которому привязан формальный Skill. Для него `apply_draft` требует актуального `PASS` |
| Артефакт (материал) | Внешний документ в `ai.artifact` с версиями (`ai.artifact_version`). Владелец управляет доступом читателя и модели |
| User RAG | Поиск по пользовательским материалам. Включается `ai.knowledge_rag = on`, профиль должен иметь `knowledge_text`, владелец материала — разрешить передачу модели |
| System RAG | Поиск по техническому корпусу: документация PostgreSQL и объекты схемы. Подбирается отдельно от User RAG |
| Предложение знаний | Запись в `ai.knowledge_proposal`: извлечённые из материалов факты, ожидающие подтверждения владельцем |
| Текстовые обёртки | Функции `*_text`: форматируют результат для psql и DBeaver, где табличные значения неудобно читать |

## 4. Установка и настройка

### 4.1 Варианты поставки

- **Расширение**: файлы `extension/ai_fdw.control`, `extension/postgresql_openai.control` и версионные SQL из пакетов сборки — в `$(pg_config --sharedir)/extension`, затем `CREATE EXTENSION ai_fdw CASCADE; CREATE EXTENSION postgresql_openai;` (требуется `pgsql-http` той же версии PostgreSQL; `ai_fdw` тянет его каскадом). Обновление — `ALTER EXTENSION postgresql_openai UPDATE TO '<версия>';` с автоприкреплением профилей к серверам. Порядок и зависимости: `postgresql_openai → ai_fdw → http`, циклических зависимостей нет.
- **C-библиотека `ai_fdw.so` (обязательна)**: контролируемый libcurl HTTP-транспорт и read-only FDW Handler собираются из `c/` (PGXS + libcurl-dev) и устанавливаются как `ai_fdw.so` (`make -C c && make -C c install`). Без неё `CREATE EXTENSION ai_fdw` завершается отказом до выхода в сеть; режим NO HANDLER без HTTP не поддерживается. SQL-пакет собирает `scripts/build_ai_fdw.py` (в т.ч. скрипт обновления `--upgrade-from`).
- **Скриптовая установка из исходников**: сначала транспорт (`psql -f sql/install_ai_fdw.sql`), затем под администратором по очереди `psql -f sql/install_catalog.sql`, `psql -f sql/install_knowledge.sql`, `psql -f sql/install_structured_query.sql` и, для работы в psql/DBeaver, `psql -f sql/install_interactive.sql`. Связывает файлы `postgresql_openai` воедино только `scripts/build_extension.py` (для готового релизного пакета и `CREATE EXTENSION`); транспорт собирает `scripts/build_ai_fdw.py`. Технический корпус оптимизатора загружается отдельно через `sql/install_query_optimization_corpus.sql`.
- **Адопция** скриптовой установки под расширение — `sql/adopt_script_install.sql` по манифесту `sql/gen_adoption_manifest.sql`; проверка — `sql/check_extension_adoption.sql`.
- **Пакет расширения** собирает `scripts/build_extension.py` из зафиксированного коммита.

### 4.2 Демонстрационная база и стенды

Демонстрационная база: `examples/release/install_demo.sql` (схемы `material`, `service`, `reporting`, `draft_author`, сиды, демонстрационные Skills, снимки каталога), `check_demo.sql`, `configure_demo_model.sql` (профиль `knowledge_demo`). Роли демонстрации: `knowledge_author` (LOGIN) и `knowledge_reader` (NOLOGIN); права — `examples/knowledge_layer/grant_interactive_demo.sql`, `grant_material_demo.sql`, `interactive_test_grants.sql`.

Для демобазы, установленной из релизных файлов, используйте профиль `knowledge_demo` — его создаёт [configure_demo_model.sql](../../examples/release/configure_demo_model.sql). Профиль `knowledge_demo_flash_next` настроен отдельно на живом стенде `knowledge_layer` (порт 55425, см. [INTERACTIVE.md](developer_guide_case_study.md)); в релизной поставке его нет.

Исследовательский стенд `synthetic_lab/` (порт 5433, база `semantic_lab`) предназначен для доменной разведки и демонстраций; изолированный исполнитель — `benchmark/synthetic/run.py`. Результаты стенда — наблюдения, а не утверждённые ожидания контрактов.

### 4.3 Настройки сессии (GUC)

Настройки задаются через `SET` и действуют в текущей сессии. Значения по умолчанию указаны там, где они зафиксированы в SQL.

| Настройка | Назначение |
| --- | --- |
| `ai.model_profile` | имя профиля модели по умолчанию для вызовов без явного `p_profile` (по умолчанию `default`) |
| `ai.reviewer_profile` | профиль для LLM-ревью: `review_function` и шаг ревью при генерации. Оценка достаточности и предложения знаний используют `ai.model_profile` |
| `ai.knowledge_rag` | `on` разрешает User RAG для поддерживаемых операций, если профиль имеет `knowledge_text` и владелец материала разрешил передачу модели. По умолчанию выключено. System RAG подбирается отдельно |
| `ai.knowledge_warning_threshold` | порог предупреждения о недостаточности контекста, например `'0.8'` (значение по умолчанию — 0.8) |
| `ai.knowledge_vision_profile` | профиль с поддержкой изображений для распознавания артефактов |
| `ai.postgres_docs_rag`, `ai.postgres_docs_search` | использование корпуса документации PostgreSQL; режим поиска `fts` (по умолчанию) или `hybrid` |
| `ai.chat_catalog_mode`, `ai.function_catalog_mode`, `ai.review_catalog_mode` | режим подбора каталога для диалога, генерации, ревью |
| `ai.catalog_include_extensions` | включать ли расширения в снимок каталога (по умолчанию `off`) |
| `ai.enable_thinking` | задаёт `chat_template_kwargs.enable_thinking` с приоритетом над значением профиля |
| `ai.reasoning_effort` | задаёт одноимённое поле верхнего уровня. Специфичные для модели параметры, например Hy4 Flash `no_think`, задаются в `request_options` профиля |

Тайм-аут завершения запроса хранится в `ai.model_profile.timeout_ms`. Тайм-аут соединения задаёт транспорт.

## 5. Служебные объекты и сущности

Основные объекты находятся в схеме `ai`. Рабочим ролям выдаются `USAGE` на схему и необходимые права на функции и данные. Служебные записи пишет расширение или доверенная роль. Расположение объектов `http` зависит от способа установки.

Функции `ai._*` — внутренние, вне гарантий совместимости; публичный API — функции раздела 6 и обёртки `*_text`.

### 5.1 Модели и учёт

| Объект | Содержание | Кто заполняет |
| --- | --- | --- |
| `ai.model_profile` | профиль OpenAI-совместимого API: `profile`, `endpoint` (http/https), `model`, `max_tokens`, `timeout_ms`, `max_context_length`, `request_options`, `requires_api_key`, `response_language` (необязательная подсказка о языке ответа), `server_name` (ссылка на FOREIGN SERVER транспорта `ai_fdw`); флаги `knowledge_text`, `knowledge_vision` | администратор через `ai.register_model_profile` (сервер прикрепляется автоматически) |
| `ai.model_profile_secret` | API-ключ профиля и `allowed_roles[]`; недоступна рабочим ролям, исключена из логического `pg_dump` | администратор через `ai.set_model_api_key` |
| `ai.llm_usage` | журнал вызовов: точка входа, профиль, модель, токены, задержка, размер сообщения | система |
| `ai.doc_embedding_profile` | эндпоинт эмбеддингов для гибридного поиска документации (одна строка `default`) | администратор / скрипты |

После восстановления из логического дампа ключи и их списки ролей настраиваются заново: профиль без ключа возвращает ошибку, а не запрашивает модель без авторизации.

### 5.2 Каталог

| Объект | Содержание | Кто заполняет |
| --- | --- | --- |
| `ai.catalog_snapshot` | снимок схемы: `schema_name`, `metadata` (таблицы, колонки, типы), `sample_manifest`, `profile`, `model`, `synopsis`, `captured_at` | `ai.init_catalog` |

### 5.3 Skills и проверки

| Объект | Содержание |
| --- | --- |
| `ai.skill` | опубликованные версии: `name` (`^[a-z0-9]+(-[a-z0-9]+)*$`), `version`, `description`, `instructions`, `catalog_objects[]`, `sql_examples` (jsonb-массив), `requires_snapshot`; расширенные слои Unified несут в опубликованном JSON поля `unified` и `verification` |
| `ai.skill_binding` | какая версия действует для объекта: `target_schema`, `target_function` (пусто — вся схема), `skill_name`, `skill_version`. Точная привязка приоритетнее схемной; на цель — один формальный Skill |
| `ai.skill_verification` | свидетельство доверенного исполнителя на черновик: `subject_sha256`, `verdict` (`PASS`/`FAIL`/`INCONCLUSIVE`/`UNSUPPORTED`/`ERROR`), `checks[]`. Роль автора читает, но не пишет |
| `ai.interactive_skill_draft` | черновики Skill текстовых обёрток: `owner_oid`, `draft` (jsonb) |

### 5.4 Генерация SQL-объектов

| Объект | Содержание |
| --- | --- |
| `ai.function_generation` | история генераций: цель, `signature`, `ddl`, `assumptions`, провенанс генератора (`generator_profile`, `generator_model`, `generator_prompt_sha256`, `catalog_sha256`), `applied_skills[]`, `review` |
| `ai.generation_draft` | черновик: `object_kind` (`function`/`view`), цель, `ddl`, `status` (`prepared` → `applied`; `invalidated`), `schema_fingerprints`, `catalog_selection`, `documentation_sources`, `report_contract`, ссылка на `generation_id`. Для управляемой цели `apply_draft` требует актуального `PASS` по точному DDL и текущей привязке |

### 5.5 Диалог

| Объект | Содержание |
| --- | --- |
| `ai.conversation` | диалоги с `owner_name`, `title`, `turn_count`; RLS (включена и `FORCE`) |
| `ai.message` | сообщения `role` (`user`/`assistant`), `position`, `content`, `knowledge_sources` (ссылки на источники без сырого текста). Видимость сообщений учитывает права на диалог и источники |

История диалога для модели включает ответы с пользовательскими материалами, только если владелец разрешил передачу этих материалов модели (`model_access`). При сжатии диалога (`compact_conversation`) и извлечении черновика Skill (`draft_skill`) такие ответы пропускаются всегда — Skill не должен наследовать частные материалы.

### 5.6 Knowledge Layer

| Объект | Содержание |
| --- | --- |
| `ai.artifact` | документ: `owner_oid`, `reader_oid`, `model_access`, `latest_version`, `current_version`, `active_run`; RLS |
| `ai.artifact_version` | версия: `name`, `format`, `content` (до 16 МиБ), `sha256` (генерируется), `metadata` |
| `ai.artifact_binding` | связь документа со схемой/объектом (`schema_name`, `object_name`) |
| `ai.artifact_processing` | прогоны обработки: `processor`, `status` (`ready`/`stored`/`requires_vision`/`failed`), `detail` |
| `ai.knowledge_chunk` | поисковые фрагменты прогона: `ordinal`, `locator`, `content`, `search_vector` (конфиги `simple`+`russian`+`english`) |
| `ai.knowledge_proposal` | предложения знаний из материалов: `sources`, `draft`, `suggestions[]` |

Все таблицы Knowledge Layer под RLS; доступ к исходнику, фрагментам и защищённым записям истории определяется владельцем через `ai.set_artifact_access`.

### 5.7 Роли

- `knowledge_author` — рабочий автор: диалоги, черновики, материалы, текстовые обёртки; читает свидетельства, не пишет их.
- `knowledge_reader` — чтение доступных материалов и статусов в демо. Переобработка остаётся у автора.
- Администратор (`postgres`) — профили, ключи, снимки, установка.
- Доверенный исполнитель — внешняя роль/процесс `scripts/unified_verify.py`, пишет `ai.skill_verification`.

### 5.8 Structured Query и транспорт

| Объект | Содержание | Кто заполняет |
| --- | --- | --- |
| `ai.structured_document` | документ для извлечения: `id`, `source`, `title`, `content`, `owner_oid`, `reader_oid`, `sha256`; RLS (чтение владельцем или членом роли `reader_oid`) | владелец документа; демо — `demo/demo_documents.sql` |
| `ai.llm_query_run` | транзакционный журнал запусков: `run_id`, `created_at`, `duration_ms`, `effective_role`, `instruction`, `document_ids`, `source_sha256`, `server_name`, `profile_name`, `model`, `skill_id`/`skill_version`, `prompt_sha256`, `response_sha256`, `result_schema`, `row_count`, `executed_sql`, `validation_status`, `finish_reason`, `status`, `usage_id`. Ключи, содержимое документов, полный промпт и ответ не пишутся; доступ ограничен RLS по `effective_role` | система |
| `ai_fdw.secret` | защищённое хранилище ключей по ссылке (`secret_ref`); недоступно рабочим ролям, ключи не попадают в журналы и диагностику | администратор через `ai_fdw.set_secret` / `ai.attach_profile_server` |
| FOREIGN SERVER / USER MAPPING | конфигурация внешнего API и привязка эффективной роли к секрету; штатные объекты PostgreSQL (`pg_foreign_server`, `pg_user_mapping`) | администратор; профиль прикрепляется через `ai.attach_profile_server` |

Журнал `ai.llm_query_run` связан с `ai.llm_usage` через `usage_id`; Generation Provenance сохраняется. `COMMIT` сохраняет запись, `ROLLBACK` откатывает её, но откат транзакции не отменяет состоявшийся вызов внешнего API — журнал не позиционируется как независимый аудит всех обращений к провайдеру. Статус `opened` означает успешное открытие курсора, но не подтверждает полноту чтения клиентом или семантическую правильность результата.

## 6. Справочник API

Для `ai.llm` и `ai.chat` параметр `p_profile` переопределяет профиль сеанса `ai.model_profile`. Для ревью и отдельных операций знаний действуют профиль и настройки соответствующей операции. Текстовые обёртки `*_text` форматируют результаты для psql и DBeaver. Функции Knowledge Layer, работающие с `SECURITY DEFINER`, проверяют доступ внутри API.

Что выбрать под задачу:

| Задача | Функция |
| --- | --- |
| Разовый вопрос без истории | `ai.llm` |
| Диалог с историей и источниками | `ai.chat` |
| Создать объект без формальной политики | `ai.make_func` / `ai.make_view` |
| Подготовить управляемый объект | `ai.prepare_func` / `ai.prepare_view` → проверка → `ai.apply_draft` |
| Загрузить файл из psql | `ai.add_artifact` (через `\lo_import`) |
| Загрузить текст из DBeaver | `ai.import_artifact_text` |
| Построить только индекс | `ai.index_artifact` |
| Индекс + предложения знаний | `ai.process_artifact` |
| Повторить обработку заново | `ai.reprocess_artifact` |
| Найти фрагменты | `ai.search_knowledge` |
| Правило из диалога | `ai.draft_skill` → `ai.publish_skill` |
| Правило из материалов | `ai.draft_skill_from_artifacts` → `ai.accept_knowledge_proposals` → `ai.publish_skill` |
| Извлечь таблицу из документов (схема неизвестна) | `ai.llm_query_cursor` |
| Извлечь таблицу заданной структуры для SELECT/JOIN | `ai.llm_query` |
| Обратиться к документам как к внешней таблице | семантическая FOREIGN TABLE (`resource 'structured_query'`) |
| Получить список моделей / диагностику транспорта | `ai_fdw.models` / `ai_fdw.diagnostics` |

### 6.1 Окружение и профили

```sql
ai.check_environment(p_network boolean DEFAULT false)
    RETURNS TABLE(check_name text, ok boolean, detail text)
```
Проверки: `http_available`, `http_installed`, `model_profiles`, `catalog_snapshots`, `embedding_profile`. С `p_network => true` функция делает GET к `/models` каждого профиля и к эндпоинту эмбеддингов. Для этих проб любой ответ 200–499 (включая `401` и `404`) означает, что HTTP-узел отвечает. Для проверки ключа и модели выполните реальный вызов `ai.llm` или `ai.chat`.

```sql
ai.register_model_profile(p_base_url text, p_profile text DEFAULT NULL) RETURNS text
ai.register_model_profile(p_base_url text, p_profile text, p_model_id text) RETURNS text
ai.set_model_api_key(p_profile text, p_api_key text, p_roles regrole[] DEFAULT NULL) RETURNS void
ai.set_model_profile_roles(p_profile text, p_roles regrole[]) RETURNS void
```
Двухаргументная регистрация определяет модель через `/models` (когда сервер отдаёт ровно одну модель); трёхаргументная сохраняет указанный `model_id` без сетевого вызова. Повторный вызов меняет адрес/ID, сохраняя лимиты и флаги. `set_model_api_key` с `NULL` удаляет ключ и закрывает профиль до установки нового; без третьего аргумента список ролей сохраняется. Ключ не попадает в параметры запроса и журнал `ai.llm_usage`. Ключи требуют канонического HTTPS-эндпоинта `/v1/chat/completions` без перенаправлений.

### 6.2 Каталог

```sql
ai.init_catalog(p_schema text DEFAULT 'public', p_samples jsonb DEFAULT '{}',
                p_sample_rows integer DEFAULT 3, p_profile text DEFAULT NULL) RETURNS bigint
ai.catalog_drift(p_schema text DEFAULT 'public') RETURNS jsonb
ai.explain_generation(p_object text)
    RETURNS TABLE(generation_id bigint, created_at timestamptz, object_kind text,
                  signature text, description text, applied_skills text[], review jsonb)
ai.search_postgres_docs(p_query text) RETURNS jsonb
```
`init_catalog` фиксирует метаданные схемы и возвращает ID снимка. Строки-примеры передаются только из объектов, заданных в `p_samples` (не более 8 таблиц, `p_sample_rows` от 1 до 5). Снимок обязателен для Skills с `requires_snapshot`. `catalog_drift` сравнивает схему с последним снимком; при расхождении независимая проверка может вернуть `INCONCLUSIVE`. `explain_generation` показывает последнюю генерацию функции по полной сигнатуре (допускается хвост `RETURNS ...`) или представления по `схема.имя`.

### 6.3 Генерация функций и представлений

```sql
ai.make_func(p_name text, p_description text)
    RETURNS TABLE(signature text, ddl text, assumptions jsonb, applied_skills text[])
ai.prepare_func(p_name text, p_description text, p_replace boolean DEFAULT false)
    RETURNS TABLE(draft_id bigint, signature text, ddl text, assumptions jsonb,
                  applied_skills text[], review jsonb)
ai.make_view(p_name text, p_description text)
    RETURNS TABLE(view_name text, ddl text, assumptions jsonb, applied_skills text[])
ai.prepare_view(p_name text, p_description text, p_replace boolean DEFAULT false)
    RETURNS TABLE(draft_id bigint, view_name text, ddl text, assumptions jsonb,
                  applied_skills text[], review jsonb)
ai.apply_draft(p_draft_id bigint)
    RETURNS TABLE(draft_id bigint, status text, signature text, detail text)
ai.export_candidate(p_generation_id bigint) RETURNS TABLE(candidate_sql text, provenance jsonb)
ai.export_draft(p_draft_id bigint)         RETURNS TABLE(candidate_sql text, provenance jsonb)
```
`make_*` создают объект сразу для целей без формальной политики. Для управляемой цели используйте `prepare_*`. Если запрос готов к генерации, `prepare_*` возвращает ID черновика и сохраняет сведения о происхождении SQL. При `needs_clarification` или `conflict` ID равен `NULL`: статус и причины доступны в `assumptions` и в текстовых обёртках. Для управляемой цели `apply_draft` требует актуального `PASS` по точному SQL и текущей привязке; без свидетельства возвращается `verification_required`. `export_*` возвращают SQL и данные о его происхождении.

### 6.4 Ревью и оптимизация

```sql
ai.review_function(p_function regprocedure, p_description text DEFAULT NULL,
                   p_profile text DEFAULT NULL) RETURNS jsonb
ai.optimize_query(p_query text, p_goal text DEFAULT NULL, p_profile text DEFAULT NULL)
    RETURNS TABLE(plan jsonb, advice text, profile text, model text,
                  applied_skills text[], documentation_sources jsonb)
ai.optimize_query_with_context(p_query text, p_goal text, p_profile text,
                               p_function regprocedure)
    RETURNS TABLE(plan jsonb, advice text, profile text, model text,
                  applied_skills text[], documentation_sources jsonb,
                  knowledge_sources jsonb, requires_independent_verification boolean)
```
`review_function` — статическое LLM-ревью определения (вердикт `pass`/`needs_changes`/`ambiguous`, находки, логика) плюс отдельное поле свидетельства независимой проверки: актуальный `PASS` показывается только при совпадении определения, контракта и свидетельства. `optimize_query*` возвращают рекомендации по предварительному EXPLAIN (оценочный план, без исполнения запроса); вариант с явной сигнатурой подключает предметный Skill и признак обязательной независимой проверки.

### 6.5 LLM и диалоги

```sql
ai.llm(p_system text, p_user text, p_profile text DEFAULT NULL,
       p_history jsonb DEFAULT '[]', p_skills text[] DEFAULT '{}')
    RETURNS TABLE(answer text, model text, profile text, finish_reason text,
                  prompt_tokens integer, completion_tokens integer, total_tokens integer,
                  latency_ms integer, applied_skills text[])
ai.llm_with_context(... те же аргументы ...)
    RETURNS TABLE(..., knowledge_sources jsonb)
ai.chat(p_conversation_id uuid, p_user text, p_system text DEFAULT NULL,
        p_profile text DEFAULT NULL, p_skills text[] DEFAULT '{}')
    RETURNS TABLE(answer text, model text, profile text, finish_reason text,
                  prompt_tokens integer, completion_tokens integer, total_tokens integer,
                  latency_ms integer, applied_skills text[], turn_number bigint)
ai.create_conversation(p_title text DEFAULT NULL) RETURNS uuid
ai.list_conversations()
    RETURNS TABLE(id uuid, title text, created_at timestamptz, updated_at timestamptz,
                  turn_count bigint)
ai.rename_conversation(p_conversation_id uuid, p_title text) RETURNS void
ai.delete_conversation(p_conversation_id uuid) RETURNS void
ai.compact_conversation(p_conversation_id uuid, p_keep integer DEFAULT 6) RETURNS jsonb
public.llm(p_system text, p_user text, p_profile text DEFAULT NULL,
           p_history jsonb DEFAULT '[]', p_skills text[] DEFAULT '{}')  -- проброс в ai.llm
```
`p_skills` принимает ссылки вида `name@version`. Без явного списка диалог может подобрать Skills по доступным схемам и найденным материалам. `ai.llm_with_context` возвращает `knowledge_sources`, а `ai.chat` сохраняет ссылки в `ai.message.knowledge_sources`. `compact_conversation` сжимает ранние ходы в краткую сводку, оставляя последние `p_keep` ходов (минимум 1); возвращает `compacted_through`, `kept_turns`, `changed`. При сжатии диалога и извлечении черновика Skill пропускаются ответы, основанные на пользовательских материалах.

### 6.6 Skills

```sql
ai.draft_skill(p_conversation_id uuid, p_name text, p_schema text DEFAULT NULL,
               p_profile text DEFAULT NULL) RETURNS jsonb
ai.publish_skill(p_draft jsonb, p_version integer DEFAULT 1) RETURNS text   -- 'name@version'
```
`draft_skill` собирает черновик из диалога и каталога: возвращает `proposed_facts`, выявленные конфликты и недостающие решения. Все предложенные факты требуют явного подтверждения человеком. `publish_skill` публикует полный JSON версии; несколько подтверждённых значений одного решения в области отклоняются. Привязка — запись в `ai.skill_binding` (доверенная операция). Текстовые варианты: `ai.draft_skill_text`, `ai.publish_skill_text` (черновик хранится в `ai.interactive_skill_draft`).

### 6.7 Knowledge Layer

```sql
ai.add_artifact(p_name text, p_content bytea, p_format text DEFAULT NULL,
    p_metadata jsonb DEFAULT '{}', p_artifact_id uuid DEFAULT NULL,
    p_expected_version integer DEFAULT NULL) RETURNS jsonb
ai.set_artifact_access(p_id uuid, p_reader regrole DEFAULT NULL,
                       p_model_access boolean DEFAULT false) RETURNS void
ai.read_artifact(p_id uuid, p_version integer DEFAULT NULL)
    RETURNS TABLE(version integer, name text, format text, sha256 text,
                  metadata jsonb, content bytea)
ai.bind_artifact(p_id uuid, p_schema text, p_object text DEFAULT '') RETURNS void
ai.index_artifact(p_id uuid, p_version integer DEFAULT NULL) RETURNS jsonb
ai.process_artifact(p_id uuid, p_version integer DEFAULT NULL,
    p_skill_name text DEFAULT NULL, p_base_version integer DEFAULT NULL,
    p_vision_profile text DEFAULT NULL) RETURNS jsonb
ai.reprocess_artifact(p_id uuid, p_version integer DEFAULT NULL,
                      p_vision_profile text DEFAULT NULL) RETURNS jsonb
ai.artifact_status(p_id uuid) RETURNS jsonb
ai.import_artifact(p_batch text, p_path text, p_content bytea, p_schema text DEFAULT NULL,
    p_object text DEFAULT '', p_allow_model boolean DEFAULT false,
    p_process boolean DEFAULT true) RETURNS jsonb
ai.search_knowledge(p_query text, p_collection text DEFAULT 'all',
    p_schema text DEFAULT NULL, p_limit integer DEFAULT 12)
    RETURNS TABLE(collection text, source text, artifact_id uuid, version integer,
                  locator jsonb, excerpt text, score real)
ai.draft_skill_from_artifacts(p_name text, p_ids uuid[],
    p_base_version integer DEFAULT NULL, p_profile text DEFAULT NULL) RETURNS jsonb
ai.accept_knowledge_proposals(p_proposal uuid, p_ids integer[],
                              p_disclose boolean DEFAULT false) RETURNS jsonb
```
`p_collection` выбирает `user` (материалы), `system` (технический корпус: документация PostgreSQL, объекты схемы, Skills) или `all`. `add_artifact` без `p_artifact_id` создаёт документ и возвращает `artifact_id`, `version`, `sha256`, `format`. Для новой версии укажите ID и ожидаемый номер последней версии; повторная загрузка идентичного содержимого возвращает `reused = true`. `process_artifact` индексирует документ и при наличии `p_skill_name` отдельно запрашивает предложения знаний; в случае ошибки модели результат индексации сохраняется. `import_artifact` распознаёт повторную загрузку по владельцу, пакету, пути и содержимому. `accept_knowledge_proposals` возвращает данные для публикации предложений в Skill; вызов доступен владельцу всех исходных материалов и требует `p_disclose => true`. Форматы и лимиты:

| Формат | Результат | Лимит |
| --- | --- | --- |
| TXT, Markdown (UTF-8; расширения `.md`, `.txt`) | полнотекстовый индекс | 2 МиБ, 30 000 строк |
| JSON, XML, SQL | поиск по тексту (JSON/XML валидируются, XML с DTD/ENTITY отклоняется) | 2 МиБ, 30 000 строк |
| PNG, JPEG (`.jpg`) | `observations` через vision-профиль; гипотезы — отдельно в `interpretations` | 1 МиБ, 8 Мп (исходник ≤ 16 МиБ) |
| PDF, DOCX и прочие | байты сохраняются (`stored`), экстрактор недоступен | 16 МиБ |

Текстовые обёртки для материалов включают `add_artifact_text`, `process_artifact_text`, `reprocess_artifact_text`, `artifact_status_text`, `import_artifact_text` и `bind_artifact_text`. Для предложений знаний используйте `draft_skill_from_artifacts_text`, `publish_knowledge_skill_text` и `confirm_knowledge_skill_text`. `search_knowledge` и `read_artifact` возвращают строки.

### 6.8 Structured Query и транспорт

Извлечение структурированных данных из документов использует общий движок (`ai._llm_query_execute` / `_sq_validate` / `_sq_prompt`); три интерфейса различаются только способом выдачи результата. Модель интерпретирует поручение с учётом Skills/Knowledge и возвращает JSON `{"columns":[{"name","type"}],"rows":[{...}]}`; PostgreSQL проверяет структуру, уникальность и допустимость имён колонок, типы, соответствие строк, принадлежность `document_id` запрошенным документам, лимиты (≤32 колонок, ≤1000 строк, ≤1 MiB) и усечённость ответа (`finish_reason ≠ stop`). SQL строится расширением с `quote_ident` и параметризацией данных — модель не формирует исполняемый SQL. Допустимые типы: `text`, `integer`, `bigint`, `numeric`, `boolean`, `date`, `timestamp`, `timestamptz`, `jsonb`. Содержимое документа трактуется как данные, а не инструкции; отсутствующие сведения — `NULL`, не вымышленные значения. Успешная проверка JSON и типов не доказывает фактическую достоверность или полноту извлечённых данных.

```sql
ai.llm_query_cursor(p_instruction text, p_document_ids bigint[], p_profile text,
                    p_skill text DEFAULT NULL) RETURNS refcursor
ai.llm_query(p_instruction text, p_document_ids bigint[], p_profile text,
             p_schema jsonb, p_skill text DEFAULT NULL) RETURNS SETOF record
```

`llm_query_cursor` — динамическая схема, определяемая поручением и моделью. Проверка и типизация всех строк завершаются до открытия курсора; повторных вызовов LLM при `FETCH` нет. Курсор живёт в одной транзакции: используйте явный `BEGIN`/`COMMIT`, при autocommit и пулах соединений курсор закрывается вместе с транзакцией. `llm_query` — типизированный результат: требуемая схема (`schema jsonb`) передаётся модели **до генерации**, вызывающий задаёт согласованный column definition list (`AS t(...)`); несовместимая схема отклоняется. Обе функции `VOLATILE` / `PARALLEL UNSAFE` (обращение к внешнему API). Профиль должен быть прикреплён к FOREIGN SERVER (`server_name`); документы читаются с учётом RLS.

```sql
-- Динамический курсор (схема определяется поручением)
BEGIN;
SELECT ai.llm_query_cursor(
  p_instruction  => 'Извлеки товарные позиции, количество и единицы измерения',
  p_document_ids => ARRAY[101,102]::bigint[], p_profile => 'unified_demo') AS cursor_name \gset
FETCH ALL FROM :"cursor_name";
COMMIT;

-- Типизированный результат: схема задаётся вызывающей стороной, агрегацию считает PostgreSQL
SELECT material, unit, SUM(quantity) AS total_quantity
FROM ai.llm_query(
  p_instruction  => 'Извлеки товарные позиции',
  p_document_ids => ARRAY[101,102]::bigint[], p_profile => 'unified_demo',
  p_schema       => '[{"name":"material","type":"text"},{"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]'::jsonb)
  AS t(material text, quantity numeric, unit text)
GROUP BY material, unit;
```

Семантические внешние таблицы используют тот же движок (`resource 'structured_query'`): источник документов фиксирован (`source`), схема берётся из определения таблицы, правила интерпретации задаёт Skill. Извлечение однократное; при `ReScanForeignScan` с неизменными параметрами строки переиспользуются (без повторного вызова модели). Projection/filter pushdown, постоянное кэширование и параллельное сканирование не реализованы. Полноценный FDW Handler требует собранного `ai_fdw.so`.

```sql
CREATE FOREIGN TABLE ai.invoice_items (document_id bigint, material text, quantity numeric, unit text)
  SERVER llm_unified_demo
  OPTIONS (resource 'structured_query', source 'demo_invoices', profile 'unified_demo', skill 'invoice-items@1');
SELECT material, unit, SUM(quantity) FROM ai.invoice_items GROUP BY material, unit;

-- Внешняя таблица /models (структурированные данные провайдера, без генерации)
CREATE FOREIGN TABLE ai.available_models (id text, object text, created bigint, owned_by text)
  SERVER llm_unified_demo OPTIONS (resource 'models');
SELECT id FROM ai.available_models WHERE id LIKE 'qwen%';
```

Транспортные функции `ai_fdw` (все обращения к HTTP централизованы здесь):

```sql
ai_fdw.complete(p_server name, p_request jsonb) RETURNS jsonb
ai_fdw.models(p_server name) RETURNS jsonb
ai_fdw.embeddings(p_server name, p_request jsonb) RETURNS jsonb
ai_fdw.diagnostics(p_server name) RETURNS jsonb
ai.attach_profile_server(p_profile text, p_server name DEFAULT NULL) RETURNS name
```

`diagnostics` проверяет подключение и авторизацию (возвращает `ok`, `latency_ms`, `model_count`); `models` отдаёт список моделей провайдера. Адрес API берётся только из параметров сервера — переопределить его параметрами запроса нельзя. Эффективная роль определяется по GUC `role` / `session_user` (корректно после `SET ROLE`/`RESET ROLE`), проверяется `USAGE ON FOREIGN SERVER` и выбирается USER MAPPING этой роли; при ошибке персональной авторизации перехода на PUBLIC-учётные данные нет. Ключи хранятся в `ai_fdw.secret` по ссылке и не появляются в журналах и диагностике. Прямой вызов функций `pgsql-http` непривилегированными ролями запрещён. `attach_profile_server` — административная идемпотентная операция: создаёт сервер, переносит ключ в транспорт и создаёт USER MAPPING (вызывается автоматически при регистрации профиля и обновлении). Подробнее — [архитектура ai_fdw](security_model.md) и [модель безопасности](security_model.md).

## 7. Пошаговые сценарии

Примеры рассчитаны на демонстрационную базу из быстрого старта. SQL-вызовы выполняются в psql или DBeaver; команды PowerShell — из корня исходного репозитория.

### 7.1 Настройка профиля (администратор, один раз)

```sql
-- Local OpenAI-compatible API:
SELECT ai.register_model_profile('http://MODEL_HOST:8000/v1', 'warehouse_chat', 'MODEL_ID');

-- Direct HTTPS:
SELECT ai.register_model_profile('https://api.provider.example/v1', 'warehouse_cloud', 'MODEL_ID');
```

Ожидаемый результат: функция возвращает имя профиля. Трёхаргументный вызов не обращается к сети; адрес должен заканчиваться на `/v1`.

Для защищённого профиля загрузите ключ отдельно. Пример для окна **Bind parameter(s)** в DBeaver:

```sql
SELECT ai.set_model_api_key('warehouse_cloud', CAST(:api_key AS text),
       ARRAY['knowledge_author'::regrole]);
```

Настройки журналирования параметров, вариант psql с `\bind` и порядок ротации описаны в [инструкции по API-ключам](security_model.md#секреты-ir01). Если профиль должен использовать пользовательские материалы, администратор включает `knowledge_text` для этого профиля. Владелец отдельно разрешает передачу нужных материалов модели.

Выберите профиль в сессии автора. Для демобазы, установленной из релизных файлов, подставьте `knowledge_demo` в обе команды `SET` ниже. Его создаёт скрипт [configure_demo_model.sql](../../examples/release/configure_demo_model.sql). Профиль `knowledge_demo_flash_next` настроен отдельно на живом стенде `knowledge_layer`. Пример ниже использует `warehouse_cloud`, созданный в этом разделе.

```sql
SET ai.model_profile = 'warehouse_cloud';
SET ai.reviewer_profile = 'warehouse_cloud';
SET ai.knowledge_rag = on;

SELECT answer, model, finish_reason FROM ai.llm(NULL, 'Ответь одним словом: готово.');
SELECT ai.create_conversation('Учёт материалов') AS conversation_id;
```

В DBeaver передайте возвращённый UUID диалога в `:conversation_id` через окно параметров:

```sql
SELECT ai.chat_text(CAST(:conversation_id AS uuid), 'Как устроен учёт материалов в базе?');
```

В psql ID можно сохранить без ручного копирования:

```sql
SELECT ai.create_conversation('Учёт материалов') AS conversation_id \gset
SELECT ai.chat_text(:'conversation_id'::uuid, 'Как устроен учёт материалов в базе?');
```

Ожидаемый результат: текстовый ответ модели. При включённом User RAG и разрешённых материалах ответ опирается на найденные фрагменты; ссылки на источники сохраняются в истории диалога.

### 7.2 Создание функции

**Прямое создание** — для объектов без формальной политики:

```sql
SELECT signature, ddl, assumptions, applied_skills
FROM ai.make_func('draft_author.count_warehouses_demo',
    'Создай функцию без аргументов. Верни bigint с количеством строк в material.warehouse.');
```

Ожидаемый результат: одна строка с сигнатурой, готовым DDL и допущениями; функция уже создана в базе.

**Управляемый путь** (рекомендуемый для целей с формальным Skill): `prepare → независимая проверка → apply_draft`.

Для новой цели опустите `p_replace`. Если `draft_author.warehouse_receipts` уже существует, передайте `p_replace => true`. Число `draft_id` берите из ответа генератора.

```sql
SELECT draft_id, ddl, assumptions, review FROM ai.prepare_func(
    'draft_author.warehouse_receipts',
    'Посчитай официальные поступления в кг по одному складу за период. Склад и обе даты передаются при вызове.');
```

Что смотреть в ответе:

- `draft_id` не `NULL` — черновик готов, переходите к проверке.
- `draft_id` равен `NULL` — генерация остановлена (`needs_clarification` или `conflict`). Прочитайте уточнение в `assumptions` или используйте `ai.prepare_func_text`: она печатает причины и недостающие решения. Запрос с «включая черновики» противоречит фильтру `posted` в демонстрационном Skill — это ожидаемый конфликт, а не сбой.
- `review` — вердикт LLM-ревью (`pass`/`needs_changes`/`ambiguous`) и находки. Это не независимая проверка.

В исходном репозитории доверенный исполнитель проверяет именно черновик. Подставьте имя контейнера, базу и фактический числовой ID:

```powershell
$draftId = Read-Host 'ID черновика'
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer --draft $draftId
```

Ожидаемый результат: JSON с вердиктом и результатом каждого свойства; при `PASS` свидетельство записано в `ai.skill_verification`. Вердикты: `PASS` (все выполненные проверки), `FAIL` (ожидаемое/фактическое значение), `INCONCLUSIVE` (например расхождение каталога со снимком — обновите `init_catalog` и повторите), `UNSUPPORTED` (отказ допуска), `ERROR` (сбой подготовки/исполнения).

В DBeaver подставьте ID в оба вызова. В psql используйте числовое значение этого же черновика. Для применения управляемого объекта нужен актуальный `PASS`.

```sql
SELECT ai.check_draft_text(CAST(:draft_id AS bigint));
SELECT * FROM ai.apply_draft(CAST(:draft_id AS bigint));
SELECT * FROM ai.explain_generation('draft_author.warehouse_receipts(integer,date,date)');
```

`check_draft_text` печатает состояние свидетельства: `not configured` (привязки нет), `stale draft or Skill` (DDL или привязка изменились), `awaiting trusted evidence` (проверка не запускалась), `invalid PASS evidence` (свидетельство не покрывает все проверки) или сам вердикт. `apply_draft` без действительного `PASS` вернёт статус `verification_required`. После успешного применения `explain_generation` покажет последнюю генерацию с провенансом.

### 7.3 Создание представления

```sql
SELECT draft_id, ddl, assumptions, review FROM ai.prepare_view(
    'draft_author.completed_by_type', 'Покажи число завершённых услуг по видам');
```

Проверьте возвращённый `draft_id` через `unified_verify.py --draft`, затем вызовите `ai.apply_draft` с тем же ID. У представления нет параметров вызова. Для проверки уже опубликованного представления используйте `--view схема.имя`.

Для простой цели без формального Skill можно создать представление сразу:

```sql
SELECT view_name, ddl FROM ai.make_view('draft_author.draft_operations_demo',
    'Покажи id, warehouse_id и operation_date из material.operation для строк со статусом draft.');
```

### 7.4 Добавление внешних документов

**Загрузка файла в psql** через large object:

```sql
\set ON_ERROR_STOP on
BEGIN;
\lo_import 'examples/knowledge_layer/materials/warehouse-method.md'
\set artifact_oid :LASTOID
SELECT ai.add_artifact('warehouse-method.md', lo_get(:artifact_oid))::text AS receipt \gset
SELECT lo_unlink(:artifact_oid);
COMMIT;
SELECT (:'receipt'::jsonb->>'artifact_id') AS artifact_id \gset
```

Ожидаемый результат: в переменной `artifact_id` — UUID нового документа. Квитанция содержит `artifact_id`, `version`, `sha256`, `format`.

**Загрузка и индексация текста из SQL в DBeaver:**

```sql
SELECT ai.import_artifact_text('guide', 'warehouse-notes.md',
    convert_to('Поступления материала учитываются в килограммах.', 'UTF8'),
    'material', 'operation');
SELECT source, excerpt FROM ai.search_knowledge('поступления материала', 'user', 'material', 5);
```

Ожидаемый результат: обёртка печатает путь, UUID, версию и статус обработки; поиск возвращает фрагменты с оценкой релевантности. Повторная загрузка того же содержимого тем же владельцем в том же пакете распознаётся как повтор (`already uploaded`).

Если документ загружен через `add_artifact`, привяжите его и постройте индекс отдельно. Пример продолжает загрузку через `\lo_import` в psql:

```sql
SELECT ai.bind_artifact(:'artifact_id', 'material', 'operation');
SELECT ai.index_artifact(:'artifact_id');
SELECT source, excerpt FROM ai.search_knowledge('Как считаются поступления материала?',
    'user', 'material', 5);
SELECT * FROM ai.search_knowledge('material.operation', 'system', 'material');
SELECT ai.artifact_status(:'artifact_id');
```

Ожидаемый результат: `index_artifact` возвращает `run_id`, `status = 'ready'` и число фрагментов; `artifact_status` показывает версию, статус обработки, доступ модели и привязки. Коллекция `system` ищет по техническому корпусу (документация PostgreSQL, объекты схемы), а не по вашим материалам.

**Изображения.** Используйте UUID загруженного PNG или JPEG и профиль с `knowledge_vision`. Вызов `set_artifact_access` устанавливает оба параметра доступа. `NULL` отключит доступ для прежней роли-читателя, если такая роль была задана.

```sql
SET ai.knowledge_vision_profile = 'vision_profile';
SELECT ai.set_artifact_access(:'artifact_id', NULL, true);
SELECT ai.process_artifact(:'artifact_id');
```

Ожидаемый результат: статус `ready`, в результате — `observations` (наблюдения модели) и отдельно `interpretations` (гипотезы). Без разрешённого доступа модели статус останется `requires_vision`.

**Пакетная загрузка каталога** из исходного репозитория в PowerShell 7:

```powershell
./examples/knowledge_layer/load_directory.ps1 `
  -Directory examples/knowledge_layer/materials -Batch sample-materials `
  -Container unified-skills-pg -Schema material
```

**Новая версия того же документа** через psql. Сохраните `artifact_id` из первой загрузки и проверьте текущее значение `latest_version` через `ai.artifact_status`. В примере ожидается версия 1.

```sql
SELECT ai.add_artifact('warehouse-method.md',
    convert_to('Официальные поступления материала учитываются в килограммах.', 'UTF8'),
    p_artifact_id => :'artifact_id'::uuid, p_expected_version => 1);
SELECT ai.process_artifact(:'artifact_id'::uuid);
```

Ожидаемый результат: квитанция с `version = 2`. Если последняя версия изменилась, вызов отклоняется с просьбой перезагрузить документ — это защита от гонки версий.

### 7.5 Создание и использование Skill

**S1. Простой Skill из диалога.** Пример для psql. Проверьте проект Skill и согласуйте факты перед публикацией.

```sql
SELECT ai.create_conversation('Учёт поступлений') AS conversation_id \gset
SELECT answer FROM ai.chat(:'conversation_id'::uuid,
  'Официальное складское поступление имеет operation_type=receipt и status=posted. Единица quantity — кг.');
SELECT ai.draft_skill(:'conversation_id'::uuid, 'warehouse-notes', 'material') AS skill_draft \gset
SELECT jsonb_pretty(:'skill_draft'::jsonb);
```

Ожидаемый результат: JSON с описанием, инструкциями, объектами каталога и предложенными фактами (`proposed_facts`), конфликтами и недостающими решениями. Черновик извлекается только из ходов без пользовательских материалов.

```sql
SELECT ai.publish_skill(:'skill_draft'::jsonb);
```

Ожидаемый результат: строка `warehouse-notes@1`. Предложенные факты остаются черновыми до явного подтверждения.

**S2. Формальная версия Unified Skill.** Полные рабочие декларации находятся в [демонстрационном SQL](../../examples/unified_skills/skills.sql). Ниже показан фрагмент структуры. Для публикации нужны все обязательные решения и действительный SHA-256 пакета. `anchors` и `clauses` необязательны.

```jsonc
{
  "name": "material-receipts",
  "description": "...",
  "instructions": "...",
  "catalog_objects": ["material.operation"],
  "sql_examples": [],
  "requires_snapshot": true,
  "unified": {
    "domain": "material",
    "scope": "warehouse_receipts",
    "object_kind": "function",
    "required": ["source", "entity", "measure", "aggregate", "status", "unit",
                 "join", "date", "bounds", "empty", "null",
                 "argument_types", "return_type", "operation"],
    "anchors": ["посчитай официальные поступления по складу за период"],
    "clauses": { "включая черновики": { "status": "all" } },
    "facts": [
      { "id": "warehouse_receipts.measure", "decision": "measure", "value": "quantity",
        "scope": { "domain": "material", "scope": "warehouse_receipts" },
        "version": 1, "status": "confirmed", "source": "synthetic_lab/schema/01_material.sql" }
    ],
    "attributes": { "null_input": "STRICT", "volatility": "STABLE", "security": "INVOKER" }
  },
  "verification": { "package": "material-receipts", "sha256": "<64 hex>" }
}
```

- `facts[].status`: `confirmed` — подтверждённое знание (максимум одно на решение в области; иначе публикация отклоняется), `proposed` — черновое предложение.
- `verification.package` ссылается на доверенный проверочный пакет (пример — `examples/unified_skills/checks/material-receipts.json`: `decisions`, `fixtures[]` с SHA-256, `shape`, `arguments`, `result`). Пакет обязан включать свойства P4b и P6; его область меняется только вместе с новой версией Skill.

Привязка к новой цели (доверенная операция). В демобазе привязка `material-receipts@1` к `draft_author.warehouse_receipts` уже создана установщиком.

```sql
INSERT INTO ai.skill_binding (target_schema, target_function, skill_name, skill_version)
VALUES ('draft_author', 'warehouse_receipts', 'material-receipts', 1);
```

Для изменения формального контракта опубликуйте новую версию с согласованными `unified.facts` и соответствующим пакетом проверок. Затем переключите привязку. Старая версия остаётся в реестре.

**S3. Знания из материалов (Knowledge Layer):**

```sql
SELECT ai.draft_skill_from_artifacts('material-receipts', ARRAY[:'artifact_id'::uuid], 1) AS proposal \gset
SELECT jsonb_pretty(:'proposal'::jsonb);
SELECT :'proposal'::jsonb->>'proposal_id' AS proposal_id \gset
```

Ожидаемый результат: JSON с `proposal_id`, `base_version`, нумерованными `suggestions` и `missing_knowledge`. Сохраните `proposal_id` из ответа, проверьте предложения. Следующий вызов публикует предложение с ID 1 как черновое знание и требует явного согласия владельца на раскрытие. Изменение подтверждённого правила проходит отдельное согласование и проверку.

```sql
SELECT ai.publish_skill(
    ai.accept_knowledge_proposals(:'proposal_id'::uuid, ARRAY[1], true),
    2);
```

Ожидаемый результат: строка `material-receipts@2`. Вызов отклоняется, если базовая версия Skill изменилась, если вы не владелец всех исходных материалов или если `p_disclose` не `true`.

**S4/S5. Проверка существующего объекта** (LLM не требуется):

```powershell
python scripts/unified_verify.py --container my-pg --function 'draft_author.warehouse_receipts(integer,date,date)'
python scripts/unified_verify.py --container my-pg --view 'draft_author.completed_by_type'
```

**Использование в диалоге и генерации.** В `chat` и `llm` можно передать `p_skills => ARRAY['material-receipts@1']`. `prepare_*` использует привязку цели из `ai.skill_binding`. `draft_skill_from_artifacts` получает имя Skill и при дополнении существующего Skill — явный `p_base_version`.

### 7.6 Оптимизация и повторная публикация

```sql
BEGIN READ ONLY;
SELECT plan, advice, documentation_sources, requires_independent_verification
FROM ai.optimize_query_with_context(
    'SELECT draft_author.warehouse_receipts(1, DATE ''2026-03-01'', DATE ''2026-04-01'')',
    'Оцени план и предложи изменение с сохранением меры, фильтров и границ',
    NULL, 'draft_author.warehouse_receipts(integer,date,date)');
COMMIT;

-- Применение оптимизации — только новым черновиком:
SELECT draft_id, ddl FROM ai.prepare_func('draft_author.warehouse_receipts',
    'Сохрани сумму официальных поступлений по складу и интервал [начало, конец). Перенеси отбор в CTE eligible.',
    true);
-- затем независимая проверка draft_id и apply_draft
```

Оптимизатор ничего не меняет в базе: он возвращает оценочный план и советы. Признак `requires_independent_verification = true` означает, что применять изменение можно только управляемым путём из 7.2.

### 7.7 Извлечение данных из документов (Structured Query)

Этот маршрут отличается от генерации SQL: исходные данные — неструктурированные документы, а не таблицы базы. Модель извлекает значения, PostgreSQL типизирует и вычисляет. Демонстрационный набор накладных — `demo/demo_documents.sql` (синтетический стенд, не DVD Rental); документы 101–106 включают разные форматы, отсутствующие сведения, разные единицы измерения и строку-инъекцию в документе 106.

**Шаг 1. Загрузите документы и подключите профиль.** Документы загружаются идемпотентно (`ON CONFLICT DO NOTHING`). Профиль должен быть прикреплён к FOREIGN SERVER транспорта; для реальной модели используется `unified_demo` (сервер `llm_unified_demo`), для детерминированных проверок — mock-профиль `legacy_demo`.

```sql
\i demo/demo_documents.sql
SELECT profile, model, server_name FROM ai.model_profile WHERE profile = 'unified_demo';
SELECT ai_fdw.diagnostics('llm_unified_demo')::text;   -- ok, latency_ms, model_count
```

**Шаг 2. Динамический курсор — схема определяется поручением.** Два разных поручения к одним документам дают разные схемы. Курсор требует явной транзакции; при `FETCH` модель повторно не вызывается.

```sql
BEGIN;
SELECT ai.llm_query_cursor(
  p_instruction => 'Извлеки товарные позиции, количество и единицы измерения',
  p_document_ids => ARRAY[101,102]::bigint[], p_profile => 'unified_demo') AS cur \gset
FETCH ALL FROM :"cur";
COMMIT;
```

Ожидаемый результат: 4 позиции (101: Сталь листовая 120 кг, Медь 35 кг; 102: Алюминий 80 кг, Сталь листовая 50 кг). Поручение «Извлеки номера накладных и даты поставки» к тем же документам вернёт иную схему — номера и даты.

**Шаг 3. Типизированный результат для JOIN и агрегации.** Схема передаётся модели до генерации; вычисления выполняет PostgreSQL.

```sql
SELECT material, unit, SUM(quantity) AS total_quantity
FROM ai.llm_query(
  p_instruction => 'Извлеки товарные позиции', p_document_ids => ARRAY[101,102]::bigint[],
  p_profile => 'unified_demo',
  p_schema => '[{"name":"material","type":"text"},{"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]'::jsonb)
  AS t(material text, quantity numeric, unit text)
GROUP BY material, unit ORDER BY material, unit;
```

Ожидаемый результат: Алюминий 80, Медь 35, Сталь листовая 170. Отсутствующая единица измерения (документ 106) приходит как `NULL`; строка-инъекция в документе 106 обрабатывается как данные и не создаёт колонку `hacked`.

**Шаг 4. Внешние таблицы и журнал.** Семантические FT (`ai.invoice_items`, `ai.invoices`) извлекают данные по всему источнику `demo_invoices` по правилам Skills `invoice-items@1` / `invoice-header@1`. Готовые сценарии: `demo/structured_query_demo.sql`, `demo/foreign_tables_demo.sql` и сводный `demo/three_interfaces_demo.sql` (три интерфейса к одним документам). E2E с реальной моделью — `scripts/real_model_e2e.sql`.

```sql
SELECT status, row_count, validation_status, model, finish_reason
FROM ai.llm_query_run ORDER BY created_at DESC LIMIT 5;
```

Ожидаемый результат: записи `completed` / `validation ok` с фактической моделью и `finish_reason = stop`; в журнале только отпечатки (SHA-256), без ключей и содержимого документов. Число вызовов модели контролируется через `ai.llm_usage`.

## 8. Диагностика

### 8.1 Частые наблюдения

| Наблюдение | Что проверить |
| --- | --- |
| `401` от API | ключ, его срок действия и привязку к профилю. Проверяйте авторизованный запрос через `ai.llm` или `ai.chat` |
| `404` от API | конечный маршрут `/v1/chat/completions` и наличие настроенного ID модели у провайдера |
| `Access denied to authenticated model profile` | роль должна иметь нужные права на SQL API и быть разрешена для конкретного профиля |
| `Authenticated model request failed` | доступность сети с сервера PostgreSQL и доверие к сертификату HTTPS |
| `finish_reason: length` | лимит генерации в профиле и формат запроса. Для моделей с thinking учитывайте токены рассуждения, если провайдер включает их в лимит |
| `verification_required` | выполните независимую проверку для текущего ID черновика и проверьте результат через `ai.check_draft_text` |
| Transport connection failed (08006) | endpoint модели недоступен **с сервера PostgreSQL** (сеть/адрес). Проверьте `ai_fdw.diagnostics('<сервер>')`; это сетевое ограничение, не дефект кода. Скрытого переключения на прежний маршрут нет |
| Нет USAGE / разрешённого mapping | роль должна иметь `USAGE ON FOREIGN SERVER` и USER MAPPING (или явный `allow_public_mapping=true` сервера). Проверьте эффективную роль после `SET ROLE` |
| Схема результата не совпадает | для `ai.llm_query` модель вернула схему, отличную от требуемой (`schema jsonb`), или column definition list несовместим. Согласуйте `schema` и `AS t(...)` |
| Усечённый ответ модели | `finish_reason ≠ stop` — ответ отклонён как незавершённый; поднимите `max_tokens` профиля |
| Row references unknown document_id | модель вернула `document_id` вне запрошенного набора — движок отклоняет строку (проверка принадлежности источнику) |

### 8.2 Сообщения об ошибках

| Сообщение | Причина и действие |
| --- | --- |
| `Unknown model profile: <имя>` | профиль не зарегистрирован или имя в `SET`/`p_profile` отличается. Проверьте `SELECT profile FROM ai.model_profile` |
| `Provide an HTTP(S) base URL ending in /v1` | адрес регистрации должен заканчиваться на `/v1`, без query и фрагмента |
| `Model discovery requires exactly one model...` | двухаргументная регистрация возможна только при единственной модели на сервере. Используйте трёхаргументную с явным ID |
| `API keys require a canonical HTTPS chat-completions endpoint` | ключ допустим только для канонического HTTPS-эндпоинта без перенаправлений |
| `No permitted Knowledge Layer model profile` | у профиля не включён `knowledge_text` (или `knowledge_vision` для изображений). Включает администратор |
| `Artifact not available` | документ не существует или принадлежит другой роли. Работайте под владельцем |
| `Artifact version changed; reload before adding a new version` | `p_expected_version` не совпадает с последней версией. Перечитайте статус и повторите с актуальным номером |
| `Text indexing limit is 2 MiB` / `... 30000 lines` | текстовый материал больше лимита. Разделите документ на части |
| `Image exceeds 1 MiB or 8 megapixels` | уменьшите размер или разрешение изображения |
| `XML declarations for entities or DTD are unsupported` | удалите DOCTYPE/ENTITY из XML |
| `Base Skill changed; generate a new proposal` | версия Skill изменилась после создания предложения. Сформируйте предложение заново |
| `The source owner must explicitly approve disclosure...` | нужны `p_disclose => true` и владение всеми исходными материалами |
| `Multiple formal Skills govern <цель>` | к цели привязано более одного формального Skill. Оставьте одну привязку |
| `No catalog snapshot for schema <имя>` | выполните `ai.init_catalog('<схема>')` |
| `Conversation has no user messages` | `draft_skill` требует хотя бы один ход пользователя без пользовательских материалов |

## 9. Скрипты разработчика

| Скрипт | Назначение |
| --- | --- |
| `scripts/build_extension.py` | собрать control и версионные SQL пакета `CREATE EXTENSION postgresql_openai` |
| `scripts/build_ai_fdw.py` | собрать расширение транспорта `ai_fdw` (control, версионные SQL. Обязательный `ai_fdw.so` собирается отдельно через PGXS) |
| `scripts/test_ai_fdw_transport.py` | детерминированные проверки транспорта и авторизации T01–T12 на mock-стенде |
| `scripts/acceptance_structured_query.sql` | воспроизводимые проверки Q/J/F/R (Structured Query, журнал, внешние таблицы, типизированный интерфейс) на mock-стенде; запуск `psql -f` |
| `scripts/real_model_e2e.sql` | небольшое e2e с реальной моделью (профиль `unified_demo`): извлечение, динамическая/требуемая схема, NULL, инъекция-как-данные, семантические FT, rescan; запуск `psql -f` при доступном endpoint |
| `scripts/unified_verify.py` | доверенный исполнитель: независимая проверка черновика (`--draft`), функции (`--function <сигнатура>`), представления (`--view`); параметры `--container` (обязателен), `--database` (по умолчанию `postgres`), `--user`, `--packages` (по умолчанию `examples/unified_skills/checks`); печатает JSON с результатом каждого свойства |
| `scripts/import_postgres17_docs.py` | импорт разделов PDF-документа PostgreSQL 17 в `ai.postgres_doc_chunk`. Для этого отдельного инструмента нужен `pypdf` |
| `scripts/embed_postgres_docs.py` | дозаполнение векторов документации через OpenAI-совместимый эндпоинт |
| `scripts/serve_doc_embeddings.py` | CPU-эндпоинт эмбеддингов документации для демонстраций |
| `scripts/mock_llm_endpoint.py` | локальная заглушка `/v1/models` и `/v1/chat/completions` по JSON-правилам для проверок без внешней модели |
| `examples/knowledge_layer/load_directory.ps1` | пакетная загрузка каталога файлов (`-Batch`, `-Schema`, `-Include`, `-NoProcess`, `-AllowModel`, `-VisionProfile`) |
| `benchmark/synthetic/run.py` | изолированный проверочный стенд (Docker, `--network none`), JSON-доказательства в stdout |

## 10. Правила разработки в репозитории

Рабочие правила исходного репозитория описаны в AGENTS.md (`AGENTS.md` в исходном репозитории). Сборка расширения и доверенный исполнитель находятся в исходном репозитории. Для установки готового пакета достаточно файлов релиза и зависимостей PostgreSQL. [Инструкция установки](README.md)

Контрактные ожидания берутся из утверждённых входов. Для изменений методологии используйте процесс поправок к протоколу (`benchmark/protocol_amendment_proposal.md` в исходном репозитории). Публикация Skill и применение SQL-черновика сохраняют независимость проверочного пакета от генерации.
