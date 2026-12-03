# postgresql_openai 0.2.13

Расширение для PostgreSQL 17 использует OpenAI-совместимый API из SQL. `ai.chat` учитывает разрешённый каталог, Skills и документы RAG. Расширение также подготавливает функции и представления, предлагает оптимизацию и показывает статус независимой проверки управляемых черновиков.

## Установка и обновление

На сервере нужен `pgsql-http` для той же версии PostgreSQL. Поместите `postgresql_openai.control` и версионные SQL-файлы из `extension/` в каталог `extension` внутри вывода `pg_config --sharedir`. В целевой базе выполните под администратором:

```sql
CREATE EXTENSION IF NOT EXISTS http;
CREATE EXTENSION postgresql_openai;
SELECT extversion FROM pg_extension WHERE extname = 'postgresql_openai';
```

Для установленной 0.2.11 или 0.2.12 сделайте резервную копию и выполните `ALTER EXTENSION postgresql_openai UPDATE TO '0.2.13';`. Для более ранней версии сначала примените миграции соответствующих выпусков до 0.2.11.

В 0.2.11 транспорт учитывает `chat_template_kwargs.enable_thinking` из профиля. Явное `SET ai.enable_thinking = on` или `off` имеет приоритет в текущей сессии. Параметр `chat_template_kwargs.reasoning_effort` по-прежнему передаётся модели. Поддерживаемые параметры зависят от сервера модели.

## Демонстрационная база

После копирования файлов расширения запустите из корня релизного репозитория:

```text
createdb knowledge_layer_demo
psql -d knowledge_layer_demo -f examples/release/install_demo.sql
psql -d knowledge_layer_demo -f examples/release/check_demo.sql
psql -d knowledge_layer_demo -v model_base_url="http://MODEL_HOST:8000/v1" -v model_id="MODEL_ID" -f examples/release/configure_demo_model.sql
```

Создание и настройку выполняет администратор. Первый скрипт создаёт схемы `material`, `service`, `reporting`, `draft_author`, синтетические записи поступлений, демонстрационные Skills и снимки каталога. Проверка работает без модели и откатывает временные записи. Адрес API должен быть доступен **серверу PostgreSQL**. Задайте пароль роли `knowledge_author` командой `\password knowledge_author` в psql, если подключаетесь по паролю. Далее используйте `knowledge_author` в SQL Editor DBeaver или в psql.

## Профили моделей

Администратор может явно указать идентификатор модели из DBeaver или psql:

```sql
SELECT ai.register_model_profile('http://MODEL_HOST:8000/v1', 'warehouse_chat', 'MODEL_ID');
SET ai.model_profile = 'warehouse_chat';
```

Профиль выбирает одну модель. Для нескольких моделей одного сервера создайте несколько профилей. Явная регистрация сохраняет настройки без обращения к серверу. Повторный вызов для того же имени меняет адрес и ID модели, сохраняя лимиты и флаги. Вызов с двумя аргументами продолжает автоматически определять модель через `/models`, если сервер возвращает одну модель.

### Прямой HTTPS с API-ключом

Сервер PostgreSQL должен иметь доступ к API провайдера и доверять его сертификату. Используйте поддерживаемую версию `pgsql-http` и актуальный `libcurl` с исправлением пересылки заголовков между протоколами и портами (не ниже 7.83.0). Подключение использует OpenAI-совместимый `/v1/chat/completions` и `Authorization: Bearer`. Укажите конечный HTTPS-адрес без перенаправлений. `pgsql-http` может повторно отправить тело запроса при перенаправлении, даже если `libcurl` убирает `Authorization` при переходе на другой адрес, порт или протокол. Регистрация с явным ID модели работает без вызова `/models`.

Администратор расширения создаёт профиль и передаёт `set_model_api_key` ключ и роли, которым разрешено его использовать. У ролей должны быть обычные права на `ai.chat` или другой выбранный вызов расширения. Сетевой доступ и выдача этих прав настраиваются отдельно.

```sql
SELECT ai.register_model_profile('https://api.provider.example/v1', 'warehouse_cloud', 'MODEL_ID');
```

В административной сессии проверьте, что запись значений параметров отключена на стороне PostgreSQL и средств аудита. Если сессия вправе менять настройки журналирования, выполните `SET log_parameter_max_length = 0;` и `SET log_parameter_max_length_on_error = 0;` перед передачей ключа. Для удалённой базы подключайтесь по TLS с проверкой сертификата. Не вводите ключ SQL-литералом и не передавайте его в аргументах командной строки.

**DBeaver.** Включите SQL Parameters в настройках SQL Editor и используйте расширенный протокол JDBC. Отключите запись значений параметров в журнале клиента. Выполните оператор ниже и введите ключ в окне **Bind parameter(s)**. Если конфигурация клиента подставляет значение прямо в текст SQL или ведёт журнал значений, загрузите ключ через psql; остальные операции доступны в DBeaver.

```sql
SELECT ai.set_model_api_key('warehouse_cloud', CAST(:api_key AS text),
    ARRAY['knowledge_author'::regrole]);
```

**psql 17+.** Запустите psql с ключом в переменной окружения `PG_LLM_API_KEY`, полученной из хранилища секретов или через скрытый ввод. В административной сессии:

```sql
\getenv api_key PG_LLM_API_KEY
SELECT ai.set_model_api_key('warehouse_cloud', $1::text, ARRAY['knowledge_author'::regrole])
\bind :api_key
\g
\unset api_key
\setenv PG_LLM_API_KEY
```

Сотрудник под разрешённой ролью выбирает профиль через `SET ai.model_profile = 'warehouse_cloud';` и затем вызывает `ai.chat` или `ai.llm`. При ротации вызовите `set_model_api_key` с новым ключом. Без третьего аргумента список ролей сохраняется. Его можно заменить отдельно с помощью `ai.set_model_profile_roles('warehouse_cloud', ARRAY['knowledge_author'::regrole])`. Пустой массив отзывает доступ у рабочих ролей. Вызов `ai.set_model_api_key('warehouse_cloud', NULL)` удаляет ключ и оставляет профиль закрытым до установки нового ключа. После изменения адреса настройте ключ заново.

Таблица ключей недоступна рабочим ролям. Ключи и их списки ролей исключены из обычного логического `pg_dump`; после восстановления администратор настраивает их заново. Профиль без восстановленного ключа возвращает ошибку, а не переходит к запросу без авторизации. Физические копии и WAL содержат сохранённые ключи и требуют соответствующей защиты. Ключ не добавляется в параметры запроса или журнал `ai.llm_usage`.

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
