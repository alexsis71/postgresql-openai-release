# Structured Query Engine

[English](../structured_query.md)

Общий механизм извлечения структурированных данных из документов через LLM.
Используется тремя интерфейсами: ai.llm_query_cursor, ai.llm_query и semantic foreign tables.

## Документы
ai.structured_document(id bigint, source, title, content, owner_oid, reader_oid, sha256).
RLS: чтение владельцем или членом роли reader_oid. Демонстрационный набор — demo/demo_documents.sql.

## Формат ответа модели
{"columns":[{"name","type"}],"rows":[{...}]}. Допустимые типы: text, integer, bigint,
numeric, boolean, date, timestamp, timestamptz, jsonb. Если провайдер поддерживает
structured output / JSON Schema — требуемая схема передаётся модели до генерации.

## Проверки на стороне PostgreSQL (ai._sq_validate)
структура JSON; уникальность и допустимость имён колонок (защита от SQL-инъекций);
допустимость типов; соответствие строк объявленной структуре; приведение значений;
проверка document_id ∈ запрошенным; лимиты (≤32 колонок, ≤1000 строк, ≤1 MiB);
обнаружение усечённого ответа (finish_reason ≠ stop). SQL строится расширением
с quote_ident и параметризацией данных; модель не формирует исполняемый SQL.

## Интерфейсы
- ai.llm_query_cursor(instruction, document_ids, profile, skill DEFAULT NULL) → refcursor.
  Проверка и типизация завершаются до открытия курсора; повторных вызовов LLM при FETCH нет.
  Курсор живёт в одной транзакции; при autocommit/пулах соединений использовать явный BEGIN/COMMIT.
- ai.llm_query(instruction, document_ids, profile, schema jsonb, skill DEFAULT NULL) → SETOF record.
  Требуемая схема передаётся модели до генерации (явный параметр схемы — санкционированный
  вариант вместо C-моста). Вызывающий задаёт согласованный column definition list;
  несовместимая схема отклоняется. VOLATILE / PARALLEL UNSAFE.
- Семантические внешние таблицы (resource 'structured_query') используют тот же движок.

## Семантические ограничения
Модель сама интерпретирует поручение с учётом Skills/Knowledge; детерминированные проверки
применяются к результату, а не к естественному языку. Успешная проверка JSON и типов не
доказывает фактическую достоверность/полноту. Отсутствующие сведения — NULL, не выдумка.
Содержимое документа трактуется как данные, а не инструкции.

## Журнал ai.llm_query_run
Транзакционный журнал (COMMIT сохраняет, ROLLBACK откатывает). Откат не отменяет состоявшийся
вызов внешнего API; журнал не позиционируется как независимый аудит обращений к провайдеру.
Поля: run_id, created_at, duration_ms, effective_role, instruction, document_ids, source_sha256,
server_name, profile_name, model, model_revision, system_fingerprint, skill_id, skill_version,
prompt_sha256, response_sha256, result_schema, row_count, executed_sql, validation_status,
finish_reason, status, usage_id. Ключи, содержимое документов, полный промпт и ответ не пишутся.
Доступ ограничен RLS по effective_role. Связь с ai.llm_usage через usage_id; Generation Provenance сохраняется.

Журнал append-only для приложения (IR08): прямые INSERT/UPDATE/DELETE отозваны, запись только
через SECURITY DEFINER `_sq_record_run` с принудительным effective_role. source_sha256 — отпечаток
фактически отправленного снимка документов; usage_id связан с конкретным вызовом; skill_id/version
отражают фактически разрешённую ссылку name@version (IR12). Требуемая JSON-схема валидируется до
вызова модели (IR11); несовпадение column definition list с результатом SRF проверяется после
генерации и стоит одного вызова. В READ ONLY Structured Query возвращает SQLSTATE `25006` до обращения к модели. Обычный EXPLAIN доступен. [Режим READ ONLY](read_only.md) Для семантических FT объявленный SERVER авторитетен (IR03).

В [примере с накладными](../../examples/structured_query/README.ru.md) показаны настройка профиля, получение типизированных строк и контрольные итоги.
