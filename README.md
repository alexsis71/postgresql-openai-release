# postgresql_openai 0.2.11

Расширение для PostgreSQL 17 использует OpenAI-совместимый API из SQL. `ai.chat` учитывает разрешённый каталог, Skills и документы RAG. Расширение также подготавливает функции и представления, предлагает оптимизацию и показывает статус независимой проверки управляемых черновиков.

## Установка и обновление

На сервере нужен `pgsql-http` для той же версии PostgreSQL. Поместите `postgresql_openai.control` и версионные SQL-файлы из `extension/` в каталог `extension` внутри вывода `pg_config --sharedir`. В целевой базе выполните под администратором:

```sql
CREATE EXTENSION IF NOT EXISTS http;
CREATE EXTENSION postgresql_openai;
SELECT extversion FROM pg_extension WHERE extname = 'postgresql_openai';
```

Для установленной 0.2.10 сделайте резервную копию и выполните `ALTER EXTENSION postgresql_openai UPDATE TO '0.2.11';`. Пакет содержит прямую миграцию с 0.2.10. Для более ранней версии сначала примените миграции соответствующих выпусков до 0.2.10.

В 0.2.11 транспорт учитывает `chat_template_kwargs.enable_thinking` из профиля. Явное `SET ai.enable_thinking = on` или `off` имеет приоритет в текущей сессии. Параметр `chat_template_kwargs.reasoning_effort` по-прежнему передаётся модели. Поддерживаемые параметры зависят от сервера модели.

## Демонстрационная база

После копирования файлов расширения запустите из корня релизного репозитория:

```text
createdb knowledge_layer_demo
psql -d knowledge_layer_demo -f examples/release/install_demo.sql
psql -d knowledge_layer_demo -f examples/release/check_demo.sql
psql -d knowledge_layer_demo -v model_endpoint="http://MODEL_HOST:8000/v1/chat/completions" -v model_id="MODEL_ID" -f examples/release/configure_demo_model.sql
```

Создание и настройку выполняет администратор. Первый скрипт создаёт схемы `material`, `service`, `reporting`, `draft_author`, синтетические записи поступлений, демонстрационные Skills и снимки каталога. Проверка работает без модели и откатывает временные записи. Адрес API должен быть доступен **серверу PostgreSQL**. Задайте пароль роли `knowledge_author` командой `\password knowledge_author` в psql, если подключаетесь по паролю. Далее используйте `knowledge_author` в SQL Editor DBeaver или в psql.

## Загрузка материала, поиск и диалог

```sql
SET ai.model_profile = 'knowledge_demo';
SET ai.reviewer_profile = 'knowledge_demo';
SET ai.knowledge_rag = on;

SELECT ai.import_artifact_text('demo', 'warehouse-method.md', convert_to($material$
Официальные поступления материала учитываются в килограммах. В отчёт входят
только проведённые операции поступления. Начало периода включается, конец исключается.
$material$, 'UTF8'), 'material');

SELECT source, excerpt FROM ai.search_knowledge('Как считаются поступления материала?', 'user', 'material', 5);
SELECT ai.create_conversation('Учёт материалов');
SELECT ai.chat_text('<UUID диалога>'::uuid,
    'Расскажи, как устроен учёт материалов в нашей базе. Каких правил не хватает?');
```

Синтетические материалы находятся в `examples/knowledge_layer/materials/`. Markdown и TXT индексируются синхронно. Для загрузки с диска в psql используйте `\lo_import` и `lo_get`, передайте содержимое в `ai.import_artifact_text`, затем удалите временный large object через `lo_unlink`. В DBeaver можно вставить текст в SQL-вызов выше. Для обработки изображений нужно отдельно настроить профиль с поддержкой изображений и разрешить отправку файла модели.

Администратор может добавить технические заметки для System RAG через `psql -d knowledge_layer_demo -f sql/install_query_optimization_corpus.sql`. User RAG хранит ссылки на версии материалов. Ответ модели следует сверять с каталогом и подтверждёнными фактами.

## Подготовка SQL

```sql
SELECT ai.prepare_func_text('draft_author.warehouse_receipts',
    'Посчитай официальные поступления по одному складу за период. Склад и обе даты передаются при вызове.', false);
SELECT ai.check_draft_text(<номер черновика>);
```

Для просмотра деклараций и результатов существуют машинные интерфейсы `ai.prepare_func`, `ai.prepare_view`, `ai.chat` и `ai.search_knowledge`. Управляемая публикация требует свидетельства от доверенного исполнителя независимой проверки. SQL-пакет включает гейт и просмотр статуса. Создание свидетельств выполняет внешний исполнитель из исследовательского репозитория.
