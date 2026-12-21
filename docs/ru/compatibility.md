# Совместимость с PostgreSQL

[English](../compatibility.md)

[Проверка 0.4.9 в CI](https://github.com/alexsis71/postgresql-openai-release/actions/runs/50780427042) включала сборку и испытания Structured Query с имитацией API на Linux. Проверялись SQL, внешние таблицы, число HTTP-запросов и разграничение доступа.

| PostgreSQL | Docker | CI |
|---|---|---|
| 17 | `postgres:17-trixie` | PASS |
| 18 | `postgres:18.7-trixie` | PASS |
| 19 | `postgres:19.0-trixie` | PASS |

[Поставка](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.9) предназначена для чистой установки. ZIP с SQL не содержит бинарной библиотеки. Архив Docker содержит файлы для сборки. Проверки не подтверждают работу непосредственно в Windows или macOS и не оценивают качество реальной модели.


## Docker и CI

[Dockerfile](../../Dockerfile) по умолчанию использует `postgres:17-trixie`. Для сборки на другой версии передайте `--build-arg POSTGRES_IMAGE=postgres:18.7-trixie` или `POSTGRES_IMAGE=postgres:19.0-trixie`. PostgreSQL, PGXS, pgsql-http и `ai_fdw.so` должны соответствовать одной основной версии. Начиная с 18 монтируйте том в `/var/lib/postgresql`, используя структуру каталогов данных официального образа.

[Матрица GitHub Actions](../../.github/workflows/compatibility.yml) закрепляет образ каждой версии, отдельно собирает библиотеку, запускает изолированную БД и [проверки с mock и счётчиком HTTP](../../examples/structured_query/check_mock.py). Локальный запуск после сборки образа — `python3 -B examples/structured_query/check_mock.py IMAGE`. Перед выпуском должен пройти каждый job для заявленной платформы. Для качества моделей и нативных ОС вне таблицы нужны отдельные проверки.
