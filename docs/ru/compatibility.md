# Совместимость с PostgreSQL

[English](../compatibility.md)

Исходники из текущего checkout собираются и устанавливают postgresql_openai **0.4.6** и ai_fdw **0.2.0** с заголовками целевого сервера. Проверки выполнены на Debian 13, Linux x86-64.

| PostgreSQL | Пакет сервера | Установка из исходников | Опубликованные материалы v0.4.6 |
|---|---|---|---|
| 17.12 | `17.12-1.pgdg13+1` | Сборка и установка прошли | Контекст Docker для PG17 и SQL-пакет обновления |
| 18.7 | `18.7-1.pgdg13+5` | Сборка и установка прошли | Бинарный пакет для PostgreSQL 18 отсутствует |
| 19.0 | `19.0-2.pgdg13+1` | Сборка и установка прошли | Бинарный пакет для PostgreSQL 19 отсутствует |

PostgreSQL 19.0 — стабильная версия PostgreSQL. Для сборки на 18 и 19 нужны правки совместимости из текущего checkout. Таблица описывает указанные версии и платформу. См. [примечания PostgreSQL 19.0](https://www.postgresql.org/docs/release/19.0/) и [опубликованные архивы расширений](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.6).

## Docker и CI

[Dockerfile](../../Dockerfile) по умолчанию использует `postgres:17-trixie`. Для сборки на другой версии передайте `--build-arg POSTGRES_IMAGE=postgres:18.7-trixie` или `POSTGRES_IMAGE=postgres:19.0-trixie`. PostgreSQL, PGXS, pgsql-http и `ai_fdw.so` должны соответствовать одной основной версии. Начиная с 18 монтируйте том в `/var/lib/postgresql`, используя структуру каталогов данных официального образа.

[Матрица GitHub Actions](../../.github/workflows/compatibility.yml) закрепляет образ каждой версии, отдельно собирает библиотеку, запускает изолированную БД и [проверки с mock и счётчиком HTTP](../../examples/structured_query/check_mock.py). Локальный запуск после сборки образа — `python3 -B examples/structured_query/check_mock.py IMAGE`. Перед выпуском должен пройти каждый job для заявленной платформы. Для качества моделей и нативных ОС вне таблицы нужны отдельные проверки.
