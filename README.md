# PostgreSQL OpenAI

**Knowledge-driven SQL development and semantic foreign tables**

[Русская документация](docs/ru/README.md) · [Quick start](#quick-start) · [Latest release](https://github.com/alexsis71/postgresql-openai-release/releases/latest) · [Developer guide](docs/developer_guide.md)

**Bring AI into PostgreSQL, not PostgreSQL into AI.**

`postgresql_openai` and `ai_fdw` integrate language models into PostgreSQL development and data processing through native SQL interfaces. Connect local or external OpenAI-compatible APIs, reuse domain knowledge, generate and review SQL, and extract typed rows from documents.

Current release: **postgresql_openai 0.4.6 / ai_fdw 0.2.0**. See [PostgreSQL compatibility](docs/compatibility.md) for tested source builds and published packages.

## From documents to SQL

Consider two invoices containing text rather than relational rows:

| Invoice | Text |
| --- | --- |
| 001 | Sheet steel — 120 kg; Copper — 35 kg |
| 002 | Aluminum — 80 kg; Sheet steel — 50 kg |

After configuring a semantic foreign table for these documents, a developer can use ordinary SQL:

```sql
SELECT material, unit, SUM(quantity) AS total
FROM ai.invoice_items
GROUP BY material, unit
ORDER BY material;
```

Illustrative result (English labels for readability):

| material | unit | total |
| --- | --- | ---: |
| Aluminum | kg | 80 |
| Copper | kg | 35 |
| Sheet steel | kg | 170 |

The model extracts values; PostgreSQL validates the structure, converts data types and performs the aggregation. The query assumes that the documents, model profile, permissions and foreign table have been configured. It is not a query against a default installation.

The same Structured Query engine provides three SQL interfaces:

| Interface | Use case |
| --- | --- |
| `ai.llm_query_cursor` | Explore documents with a dynamic result schema |
| `ai.llm_query` | Return typed rows for SELECT, JOIN and aggregation |
| Semantic FOREIGN TABLE | Expose a configured document source as a reusable SQL relation |

Run the [standalone invoice demo](examples/structured_query/README.md) or see [Structured Query](docs/structured_query.md) for the interface contracts.

## What makes the project different

- **Knowledge-driven SQL development.** Generate and review functions and views using database metadata, documentation and domain knowledge. For managed targets, the controlled prepare/verify/apply workflow requires current independent verification evidence before a draft can be applied.
- **Unified Skills.** Versioned, reusable domain rules, SQL examples and object bindings supply context for generation, review and extraction. Formal Skills can additionally refer to independent verification packages.
- **Knowledge Layer and RAG.** Search authorized business materials and PostgreSQL documentation; review and confirm proposed domain facts.
- **Semantic foreign tables.** Extract information from documents into declared relational schemas. PostgreSQL handles JOIN, filtering and aggregation rather than delegating these computations to a model.
- **PostgreSQL-native transport.** The mandatory `ai_fdw.so` library uses libcurl for completions, embeddings, model discovery and diagnostics. FOREIGN SERVER and USER MAPPING control endpoints and credentials. Redirects are rejected. `pgsql-http` remains a compatibility dependency.

## Architecture

```mermaid
flowchart TD
    U["PostgreSQL<br/>users and apps"]
    U --> G["SQL generation<br/>and review"]
    U --> Q["Structured Query"]
    U --> C["AI chat"]
    K["Knowledge and<br/>Unified Skills"] --> G
    K --> Q
    K --> C
    G --> T["ai_fdw:<br/>unified transport"]
    Q --> T
    C --> T
    T --> L["Local and external<br/>LLM APIs"]
    Q --> R["Typed rows:<br/>cursor, function,<br/>foreign table"]
    G --> V["Independent<br/>verification"]
```

The design separates interpretation from computation. Language models interpret instructions and generate candidates; PostgreSQL supplies types, relational operations, privileges and verifiable execution. Structural validity is not proof of factual accuracy.

## Quick start

1. Download the [latest release](https://github.com/alexsis71/postgresql-openai-release/releases/latest) and check its `SHA256SUMS`. For a new installation, use the Docker archive or build the native library and install the extension files as described below.
2. Follow [Docker](#docker) or [native installation](#installation). Verify the extension versions before proceeding.
3. Follow the [invoice quick start](examples/structured_query/README.md) to set up a separate database, configure a local or hosted API and make a first SQL model call.
4. Run the invoice queries or explore [independent verification for warehouse receipts](examples/unified_skills/checks/README.md).

The [warehouse case study](docs/developer_guide_case_study.md) covers the Knowledge Layer and the managed SQL workflow.

## Known limitations

- Extraction is model-dependent; valid types and source document IDs do not guarantee accurate or complete extraction, or exact grounding in a source excerpt.
- Results are materialized per Foreign Scan node. Separate nodes, including a self-join, can generate independent calls and different results. Explicit materialization can help reuse a result.
- Structured Query requires a read-write transaction. Since 0.4.6 it returns SQLSTATE `25006` for read-only extraction before contacting the model. Plain EXPLAIN and eligible read-only operations remain available.
- External requests cannot be rolled back. The transactional journal is not an independent audit of every external call.
- The typed function requires both a JSON schema and a matching SQL column definition list. A mismatch between them can be detected after a model call.
- Managed SQL requires current independent verification evidence. The public verification package covers the warehouse receipts function.

See [security model](docs/security_model.md), [read-only transactions](docs/read_only.md) and [release notes](docs/release_notes.md).

## Installation

The server needs pgsql-http for its PostgreSQL major version. See [compatibility](docs/compatibility.md). For a new native installation, build `ai_fdw.so` from `c/` using the target PostgreSQL server headers, PGXS, and libcurl development files. An existing compatible ai_fdw 0.2.0 installation can use the SQL package directly.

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

Build from the repository root. The default Debian-based image uses PostgreSQL 17. The source Dockerfile also accepts a Debian trixie PostgreSQL base image via `--build-arg POSTGRES_IMAGE=...` and builds `ai_fdw.so` for that major. The original 0.4.6 Docker archive remains the PostgreSQL 17 build context. PostgreSQL 18 and 19 images expect a volume at `/var/lib/postgresql`; the command below uses the PostgreSQL 17 path.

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

## Community

Technical feedback, reproducible issues and practical use cases are welcome. See [Contributing](CONTRIBUTING.md), [Roadmap](ROADMAP.md), [Security reporting](SECURITY.md) and [GitHub Issues](https://github.com/alexsis71/postgresql-openai-release/issues).

This is the public release repository. Some development tooling is maintained separately. No repository-wide license is currently declared; public availability does not itself grant permission to redistribute or modify the code. See applicable notices and contact the maintainer about licensing.
