# postgresql_openai 0.4.5

[English documentation](../../README.md)

Расширение для PostgreSQL 17 использует OpenAI-совместимый API из SQL. Выпуск включает транспорт ai_fdw 0.2.0, Structured Query для извлечения данных из документов, SQL-курсор и семантические внешние таблицы. ai_fdw связывает секреты с сервером, адресом и списком ролей. Транспорт отклоняет HTTP-редиректы.

## Установка

На сервере нужен PostgreSQL 17 с pgsql-http. Библиотека ai_fdw.so обязательна. К GitHub-релизу приложена сборка для PostgreSQL 17.12 на Debian 13 amd64 с libcurl. Для другой среды соберите библиотеку из каталога c с заголовками целевого PostgreSQL, PGXS и libcurl-dev.

```sh
make -C c PG_CONFIG=/path/to/pg_config
sudo make -C c PG_CONFIG=/path/to/pg_config install
```

При использовании готовой сборки скопируйте lib/ai_fdw.so из архива в каталог, который возвращает pg_config --pkglibdir. Файлы .control и .sql из extension/ скопируйте в каталог extension внутри pg_config --sharedir. В целевой БД выполните от администратора.

```sql
CREATE EXTENSION ai_fdw CASCADE;
CREATE EXTENSION postgresql_openai;
SELECT extname, extversion FROM pg_extension
WHERE extname IN ('ai_fdw', 'postgresql_openai') ORDER BY extname;
```

Ожидаемые версии — ai_fdw 0.2.0 и postgresql_openai 0.4.5.

## Docker

Соберите образ из корня релизного репозитория или из распакованного архива для Docker. Dockerfile собирает ai_fdw.so для PostgreSQL 17 и устанавливает pgsql-http.

```sh
docker build -t postgresql-openai:0.4.5 .
docker run -d --name postgresql-openai \
  --env POSTGRES_DB=ai_demo \
  --env POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
  --mount type=bind,source=/absolute/path/to/postgres_password,target=/run/secrets/postgres_password,readonly \
  --mount source=postgresql-openai-data,target=/var/lib/postgresql/data \
  -p 127.0.0.1:5432:5432 postgresql-openai:0.4.5
docker exec postgresql-openai psql -U postgres -d ai_demo -c '\dx'
```

Укажите абсолютный путь к подготовленному файлу пароля. При первом запуске с пустым томом образ создаёт ai_fdw 0.2.0 и postgresql_openai 0.4.5 в базе POSTGRES_DB. Для существующего тома примените SQL-обновления из следующего раздела. [Инициализация официального образа PostgreSQL](https://github.com/docker-library/docs/blob/master/postgres/README.md#initialization-scripts)


## Обновление

Сделайте резервную копию и установите новые файлы расширений и библиотеку. Если ai_fdw ещё отсутствует, создайте его через CREATE EXTENSION ai_fdw CASCADE. Для установленного ai_fdw 0.1.0 сначала обновите транспорт. Затем обновите postgresql_openai.

```sql
ALTER EXTENSION ai_fdw UPDATE TO '0.2.0';
ALTER EXTENSION postgresql_openai UPDATE TO '0.4.5';
```

Прямые скрипты обновления postgresql_openai включены для 0.2.13, 0.2.14, 0.4.2 и 0.4.4. При переходе с другой версии проверьте доступный маршрут обновления. Профили без сервера привязываются во время миграции. Неоднозначные привязки секретов требуют явной настройки администратором. [Руководство по миграции](migration_guide.md)

## Дальше

- [Руководство разработчика](developer_guide.md)
- [Практический кейс по складским поступлениям](developer_guide_case_study.md)
- [Structured Query](structured_query.md)
- [Модель безопасности](security_model.md)
- Демо на отдельной БД: запустите examples/release/install_demo.sql, затем examples/release/check_demo.sql. Подключение модели настраивает examples/release/configure_demo_model.sql.
- [Примечания к выпуску](release_notes.md)
