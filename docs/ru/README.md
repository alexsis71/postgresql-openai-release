# PostgreSQL OpenAI

**От накопленных знаний к проверяемому SQL**

[English documentation](../../README.md) · [Быстрый старт](#быстрый-старт) · [Последний релиз](https://github.com/alexsis71/postgresql-openai-release/releases/latest) · [Руководство разработчика](developer_guide.md)

**Встраиваем ИИ в PostgreSQL, а не PostgreSQL в ИИ.**

Расширения `postgresql_openai` и `ai_fdw` позволяют использовать языковые модели непосредственно внутри PostgreSQL для разработки SQL и работы с данными. Проект объединяет предметные знания, переиспользуемые Skills, генерацию и проверку SQL, извлечение типизированных строк из документов и штатные механизмы управления доступом.

Текущая версия: **postgresql_openai 0.4.7 / ai_fdw 0.2.0**. Проверенные сборки из исходников и опубликованные пакеты перечислены в [матрице совместимости](compatibility.md).

## От документов к таблицам

Представим две текстовые накладные:

| Накладная | Содержание |
| --- | --- |
| 001 | Сталь листовая — 120 кг; Медь — 35 кг |
| 002 | Алюминий — 80 кг; Сталь листовая — 50 кг |

После настройки семантической внешней таблицы над этими документами можно выполнить обычный SQL-запрос:

```sql
SELECT material, unit, SUM(quantity) AS total
FROM ai.invoice_items
GROUP BY material, unit
ORDER BY material;
```

Ожидаемый результат основного сценария с англоязычными накладными:

| material | unit | total |
| --- | --- | ---: |
| Aluminum | kg | 80 |
| Copper | kg | 35 |
| Sheet steel | kg | 170 |

Модель извлекает значения, а PostgreSQL проверяет структуру, преобразует типы и выполняет агрегирование. Пример предполагает, что документы, профиль модели, права и внешняя таблица уже настроены. Это не запрос к только что установленному расширению.

Один движок Structured Query предоставляет три интерфейса:

| Интерфейс | Назначение |
| --- | --- |
| `ai.llm_query_cursor` | Исследование документов с динамической структурой результата |
| `ai.llm_query` | Типизированные строки для SELECT, JOIN и агрегирования |
| Semantic FOREIGN TABLE | Переиспользуемое реляционное представление настроенного источника документов |

Запустите [автономное демо накладных](../../examples/structured_query/README.ru.md). Сигнатуры описаны в [Structured Query](structured_query.md).

## Основные возможности

- **Генерация проверяемого SQL.** Создание и ревью функций и представлений с учётом метаданных БД, документации и предметных знаний. Для управляемых объектов применение черновика требует актуального свидетельства независимой проверки.
- **Unified Skills.** Версионируемые предметные правила, примеры SQL и привязки к объектам. Знания используются при генерации, ревью и извлечении информации. Формальные Skills могут ссылаться на независимые пакеты проверки.
- **Knowledge Layer и RAG.** Поиск по разрешённым пользовательским материалам и документации PostgreSQL, подтверждение предложенных предметных знаний.
- **Семантические внешние таблицы.** Извлечение информации в объявленную реляционную схему. JOIN, фильтрацию и агрегирование выполняет PostgreSQL.
- **Единый транспорт.** Обязательная библиотека `ai_fdw.so` использует libcurl для completions, embeddings, обнаружения моделей и диагностики. FOREIGN SERVER и USER MAPPING управляют подключениями и учётными данными. HTTP-редиректы отклоняются. `pgsql-http` остаётся зависимостью совместимости.

## Архитектура

```mermaid
flowchart TD
    U["PostgreSQL<br/>пользователи<br/>и приложения"]
    U --> G["Генерация<br/>и ревью SQL"]
    U --> Q["Structured Query"]
    U --> C["Диалог с ИИ"]
    K["Knowledge и<br/>Unified Skills"] --> G
    K --> Q
    K --> C
    G --> T["ai_fdw:<br/>единый транспорт"]
    Q --> T
    C --> T
    T --> L["Локальные<br/>и внешние<br/>LLM API"]
    Q --> R["Типизированные<br/>строки: курсор,<br/>функция, FDW"]
    G --> V["Независимая<br/>проверка"]
```

Модель занимается интерпретацией и генерацией. PostgreSQL отвечает за типы, реляционные операции, права доступа и проверяемое исполнение. Корректная структура не является доказательством достоверности данных.

## Быстрый старт

1. Скачайте [последний релиз](https://github.com/alexsis71/postgresql-openai-release/releases/latest) и проверьте контрольные суммы `SHA256SUMS`.
2. Выполните установку через [Docker](#docker) либо [самостоятельную сборку](#установка). Проверьте версии расширений.
3. Настройте отдельную БД и подключите модель по [быстрому старту для накладных](../../examples/structured_query/README.ru.md).
4. Выполните запросы к накладным или [независимую проверку складских поступлений](../../examples/unified_skills/checks/README.ru.md).

## Известные ограничения

- Точность и полнота извлечения зависят от модели. Проверка структуры, типов и принадлежности document_id набору источников не гарантирует достоверность и точную привязку к фрагменту документа.
- Материализация действует на уровне одного узла Foreign Scan. Отдельные узлы, включая self-join, могут вызвать модель независимо и получить разные результаты. Явная материализация помогает переиспользовать один результат.
- Structured Query требует READ WRITE. Начиная с 0.4.6 извлечение в READ ONLY возвращает SQLSTATE `25006` до HTTP-вызова. Обычный EXPLAIN и допустимые операции чтения остаются доступны.
- Откат SQL-транзакции не отменяет внешний запрос. Транзакционный журнал не является независимым аудитом всех внешних вызовов.
- Типизированная функция требует JSON-схему и согласованный список колонок SQL. Несовпадение может быть обнаружено после обращения к модели.
- Для управляемого SQL требуется актуальное свидетельство независимой проверки. Публичный пакет проверки охватывает функцию складских поступлений.

См. [модель безопасности](security_model.md), [READ ONLY](read_only.md) и [примечания к выпуску](release_notes.md).

## Установка

На сервере нужен pgsql-http для целевой основной версии PostgreSQL. См. [совместимость](compatibility.md). Для новой установки без Docker соберите `ai_fdw.so` из каталога `c/` с заголовками целевого PostgreSQL, PGXS и libcurl-dev. При наличии совместимой установки ai_fdw 0.2.0 можно сразу использовать SQL-пакет.

```sh
make -C c PG_CONFIG=/path/to/pg_config
sudo make -C c PG_CONFIG=/path/to/pg_config install
```

Файлы .control и .sql из extension/ скопируйте в каталог extension внутри pg_config --sharedir. В целевой БД выполните от администратора.

```sql
CREATE EXTENSION ai_fdw CASCADE;
CREATE EXTENSION postgresql_openai;
SELECT extname, extversion FROM pg_extension
WHERE extname IN ('ai_fdw', 'postgresql_openai') ORDER BY extname;
```

Ожидаемые версии — ai_fdw 0.2.0 и postgresql_openai 0.4.7.

## Docker

Соберите образ из корня репозитория. По умолчанию используется PostgreSQL 17 на Debian. Параметр `--build-arg POSTGRES_IMAGE=...` позволяет выбрать образ PostgreSQL на Debian trixie и собрать библиотеку для его основной версии. Для PostgreSQL 18 и 19 том монтируется в `/var/lib/postgresql`. Ниже указана точка монтирования для PostgreSQL 17.

```sh
docker build -t postgresql-openai:0.4.7 .
docker run -d --name postgresql-openai \
  --env POSTGRES_DB=ai_demo \
  --env POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
  --mount type=bind,source=/absolute/path/to/postgres_password,target=/run/secrets/postgres_password,readonly \
  --mount source=postgresql-openai-data,target=/var/lib/postgresql/data \
  -p 127.0.0.1:5432:5432 postgresql-openai:0.4.7
docker exec postgresql-openai psql -U postgres -d ai_demo -c '\dx'
```

Укажите абсолютный путь к подготовленному файлу пароля. При первом запуске с пустым томом образ создаёт ai_fdw 0.2.0 и postgresql_openai 0.4.7 в базе POSTGRES_DB. Для существующего тома примените SQL-обновления из следующего раздела. [Инициализация официального образа PostgreSQL](https://github.com/docker-library/docs/blob/master/postgres/README.md#initialization-scripts)


## Обновление

Сделайте резервную копию и установите новые файлы расширений и библиотеку. Если ai_fdw ещё отсутствует, создайте его через CREATE EXTENSION ai_fdw CASCADE. Для установленного ai_fdw 0.1.0 сначала обновите транспорт. Затем обновите postgresql_openai.

```sql
ALTER EXTENSION ai_fdw UPDATE TO '0.2.0';
ALTER EXTENSION postgresql_openai UPDATE TO '0.4.7';
```

SQL-пакет поддерживает прямое обновление с 0.4.6. В Docker-архив также входят прежние маршруты обновления с 0.2.13, 0.2.14, 0.4.2 и 0.4.4 через 0.4.5 и 0.4.6. Профили без сервера привязываются во время миграции. Неоднозначные привязки секретов требуют явной настройки администратором. [Руководство по миграции](migration_guide.md)

## Дальше

- [Руководство разработчика](developer_guide.md)
- [Практический кейс по складским поступлениям](developer_guide_case_study.md)
- [Structured Query](structured_query.md)
- [Модель безопасности](security_model.md)
- [Режим READ ONLY](read_only.md)
- [Управление reasoning по профилям в 0.4.7](reasoning.md)
- Демо на отдельной БД: запустите [install_demo.sql](../../examples/release/install_demo.sql), затем [check_demo.sql](../../examples/release/check_demo.sql). Подключение модели настраивает [configure_demo_model.sql](../../examples/release/configure_demo_model.sql).
- [Примечания к выпуску](release_notes.md)

## Сообщество

Приветствуются технические замечания, воспроизводимые ошибки и практические сценарии. См. [участие в проекте](../../CONTRIBUTING.md), [дорожную карту](../../ROADMAP.md), [сообщения об уязвимостях](../../SECURITY.md) и [GitHub Issues](https://github.com/alexsis71/postgresql-openai-release/issues).

Материалы проекта в этом checkout доступны по [PostgreSQL License](../../LICENSE). Лицензии зависимостей перечислены в [уведомлениях о сторонних компонентах](../../THIRD_PARTY_NOTICES.md).
