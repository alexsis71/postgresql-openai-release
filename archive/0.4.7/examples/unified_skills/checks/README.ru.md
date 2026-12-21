> **Архив 0.4.7. Команды рассчитаны на полное дерево прежней версии. Не выполняйте их на 0.4.9.** [v0.4.7](https://github.com/alexsis71/postgresql-openai-release/tree/v0.4.7)

# Независимая проверка складских поступлений

[English](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/checks/README.md)

Задача склада — количество проведённых поступлений в кг по одному складу за период `[начало, конец)`. При пустой выборке результат равен нулю, при NULL-аргументе — NULL. [Складское демо](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#2-быстрый-старт) устанавливает синтетические данные, формальный Skill и снимок каталога. [Кейс складских поступлений](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide_case_study.md) также показывает загрузку, поиск и подтверждение знаний.

Понадобятся публичный checkout, Python 3.10+, Docker, отдельный контейнер PostgreSQL с файлами расширений и доступный из контейнера API модели. Ниже контейнер называется `my-pg`. Скрипт привязки публикует `material-receipts@2` с прежними правилами и проверками, фиксируя SHA-256 публичного пакета. Выполните установку один раз.

```sh
docker exec my-pg createdb -U postgres knowledge_layer_demo
docker cp examples my-pg:/tmp/examples
docker cp synthetic_lab my-pg:/tmp/synthetic_lab
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -f /tmp/examples/release/install_demo.sql \
  -f /tmp/examples/unified_skills/checks/bind_public_receipts.sql
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -v model_base_url=https://MODEL_HOST/v1 -v model_id=MODEL_ID \
  -f /tmp/examples/release/configure_demo_model.sql
docker pull postgres@sha256:a77aa70e641402a21411b92b721c58d10f23b50ae5fdd2333efd22d166e1e5f7
```

Если нужен ключ, настройте его для допущенных ролей по [руководству](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide.md#2-быстрый-старт). Доверенный исполнитель сверяет SHA-256 пакета и фикстур и запускает проверку в отдельном контейнере без сети. Значения эталона зафиксированы в публичном пакете.

## Негативный контроль

```sh
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -f /tmp/examples/unified_skills/checks/negative_receipts.sql
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo \
  --function 'draft_author.warehouse_receipts(integer,date,date)'
```

Функция компилируется и проходит контроль структуры P6. Пропущен фильтр `posted`, поэтому проверка P4b `m02-1` получает **17,5 кг** вместо **11,5 кг**. Итог — `FAIL`, код выхода 1. Режим проверки уже установленного объекта выводит результат без записи свидетельства для черновика.

## Подготовка, проверка и применение

```sh
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -f /tmp/examples/unified_skills/checks/prepare_receipts.sql
```

Запишите ID черновика. Если модель или предварительная проверка остановит подготовку, посмотрите причину в выводе. От роли `knowledge_author` проверьте DDL и статус через `ai.check_draft_text(DRAFT_ID)`. До проверки ожидается `awaiting trusted evidence`.

```sh
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo --draft DRAFT_ID
```

Команду запускает доверенный оператор с правом записи в `ai.skill_verification`. Модель и автор черновика не меняют пакет и не записывают свидетельства. После действующего PASS подключитесь к складской БД, подставьте номер черновика и выполните команды.

```sql
SET ROLE knowledge_author;
SELECT ai.check_draft_text(DRAFT_ID);
SELECT ai.apply_draft_text(DRAFT_ID);
SELECT draft_author.warehouse_receipts(1, DATE '2026-03-01', DATE '2026-04-01') AS result_kg,
       (SELECT sum(quantity) FROM material.operation
        WHERE warehouse_id = 1 AND operation_type = 'receipt' AND status = 'posted'
          AND operation_date >= DATE '2026-03-01' AND operation_date < DATE '2026-04-01') AS source_kg;
RESET ROLE;
```

Ожидается **22 кг** и в функции, и в прямом запросе. При изменении черновика, политики или срока действия свидетельства повторите проверку. Публичный пакет охватывает эту функцию. Исходные пакеты для остальных объектов описаны в складском кейсе.
