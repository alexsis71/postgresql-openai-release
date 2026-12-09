# postgresql_openai 0.4.6

[Русская документация](docs/ru/README.md)

Use an OpenAI-compatible API from SQL in PostgreSQL 17. The Docker build includes the ai_fdw 0.2.0 transport and Structured Query for extracting typed data from documents through a SQL cursor, a table function, or a semantic foreign table. ai_fdw binds credentials to the server, endpoint, and allowed roles. The transport rejects HTTP redirects.

## Installation

The server needs PostgreSQL 17 and pgsql-http. For a new native installation, build `ai_fdw.so` from `c/` using the target PostgreSQL server headers, PGXS, and libcurl development files. An existing compatible ai_fdw 0.2.0 installation can use the SQL package directly.

```sh
make -C c PG_CONFIG=/path/to/pg_config
sudo make -C c PG_CONFIG=/path/to/pg_config install
```

Copy the control and SQL files from `extension/` into the `extension` subdirectory of `pg_config --sharedir`. Run the following in the target database as an administrator.

```sql
CREATE EXTENSION ai_fdw CASCADE;
CREATE EXTENSION postgresql_openai;
SELECT extname, extversion FROM pg_extension
WHERE extname IN ('ai_fdw', 'postgresql_openai') ORDER BY extname;
```

Expected versions are ai_fdw 0.2.0 and postgresql_openai 0.4.6.

## Docker

Build from the release repository root or the extracted Docker archive. The Dockerfile builds `ai_fdw.so` for PostgreSQL 17 and installs pgsql-http.

```sh
docker build -t postgresql-openai:0.4.6 .
docker run -d --name postgresql-openai \
  --env POSTGRES_DB=ai_demo \
  --env POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
  --mount type=bind,source=/absolute/path/to/postgres_password,target=/run/secrets/postgres_password,readonly \
  --mount source=postgresql-openai-data,target=/var/lib/postgresql/data \
  -p 127.0.0.1:5432:5432 postgresql-openai:0.4.6
docker exec postgresql-openai psql -U postgres -d ai_demo -c '\dx'
```

Use the absolute path to the password file. On first startup with an empty volume, the image creates ai_fdw 0.2.0 and postgresql_openai 0.4.6 in `POSTGRES_DB`. For an existing volume, apply the SQL upgrade steps below. [Official PostgreSQL image initialization](https://github.com/docker-library/docs/blob/master/postgres/README.md#initialization-scripts)

## Upgrading

Back up the database and install the new extension files and library. If ai_fdw is absent, run `CREATE EXTENSION ai_fdw CASCADE`. If ai_fdw 0.1.0 is installed, upgrade it before postgresql_openai.

```sql
ALTER EXTENSION ai_fdw UPDATE TO '0.2.0';
ALTER EXTENSION postgresql_openai UPDATE TO '0.4.6';
```

The SQL package supports a direct upgrade from 0.4.5. The full Docker archive also includes the existing upgrade paths from 0.2.13, 0.2.14, 0.4.2, and 0.4.4 via 0.4.5. Migration attaches profiles that lack a server. An administrator must resolve ambiguous secret bindings. [Migration guide](docs/migration_guide.md)

## More information

- [Developer guide](docs/developer_guide.md)
- [Case study: warehouse receipts](docs/developer_guide_case_study.md)
- [Structured Query](docs/structured_query.md)
- [Security model](docs/security_model.md)
- [Read-only transactions](docs/read_only.md)
- [Release notes](docs/release_notes.md)
- To try the demo in a separate database, run [install_demo.sql](examples/release/install_demo.sql) and [check_demo.sql](examples/release/check_demo.sql). Use [configure_demo_model.sql](examples/release/configure_demo_model.sql) to configure the model endpoint.
