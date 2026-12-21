# PostgreSQL OpenAI

**From domain knowledge to verifiable SQL.**

[Русская документация](docs/ru/README.md) · [Quick start](#quick-start) · [Release v0.4.9](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.9) · [Monthly report walkthrough (Russian)](docs/ru/grs_monthly_report.md)

A SQL query can run without errors and still return the wrong number. PostgreSQL OpenAI helps developers keep the rules behind a report in PostgreSQL, give those rules to a language model, and check the resulting SQL against independently prepared expectations.

The project consists of two extensions: `postgresql_openai` manages knowledge, SQL drafts, review, and document extraction; `ai_fdw` connects PostgreSQL to local or hosted OpenAI-compatible model APIs. The model proposes rules, code, or extracted values. PostgreSQL executes the SQL and performs relational operations.

**Current release: `postgresql_openai` 0.4.9 and `ai_fdw` 0.2.0.** Use a fresh database (and an empty Docker volume if using Docker). This release does not include an `ALTER EXTENSION UPDATE` path from earlier versions.

## A query that works, but gets the total wrong

In the [synthetic monthly reporting example](docs/ru/grs_monthly_report.md), two queries calculate August's volume for fulfilled requests. Neither raises an error.

| Calculation | Result, million m³ | What happened |
| --- | ---: | --- |
| Naive `LEFT JOIN` | 3.70 | A point linked to three stations contributes 0.40 three times instead of once. |
| Naive `INNER JOIN` | 3.55 | The shared point is still counted three times, and an unassigned point worth 0.15 disappears. |
| Expected result | **2.90** | The reporting rules count each point's volume once, including the unassigned point. |

The schema tells us which points are linked to which stations. It does not tell us how the report should count a shared point, or whether a published zero means the same thing as a missing total. Those rules come from the people who own the report.

Later in the walkthrough, the owner changes the rule for unassigned points. Hiding those points changes the report from 18 rows to 15, but leaves the **received** volume at 5.80. Excluding their volume from the calculation also produces 15 rows, but the total falls to 5.50. The published total is still 5.80, so the difference of −0.30 is expected. Neither a matching row count nor a matching published total is enough to establish correctness.

## How the SQL development workflow works

1. **Capture the rules.** The Knowledge Layer keeps source material, such as a calculation guide or an answer from a domain expert, alongside the database. `ai.draft_skill` proposes decisions with sources. A person reviews the proposals and chooses which to confirm.
2. **Publish a versioned Skill.** `ai.formalize_skill` turns the selected decisions into a formal Skill. Publishing a version and binding it to a database object are separate steps. The Skill records what the object should return, which rows count, and how to handle missing data. This is its **semantic contract**: expected behavior, not a prescribed SQL implementation.
3. **Prepare and review a draft.** `ai.prepare_func` or `ai.prepare_view` uses the applicable rules. Preflight can stop before generating SQL if it detects a conflict or needs clarification. After generation, model review can flag a draft for changes. A review of `pass` is useful feedback, not a data test.
4. **Check the result before committing.** Inspect the draft, apply it with `ai.apply_draft` in an open transaction, and run the relevant checks. The walkthrough compares complete actual and expected rows using `EXCEPT ALL` in both directions, preserving duplicate counts. The developer decides whether to commit or roll back. Version 0.4.9 does not require an external verification receipt to apply a draft.
5. **See what changed.** `ai.describe_contract` describes a function or view and the requirements that apply. A changed Skill binding does not rewrite existing SQL. The walkthrough shows `definition = same` and `requirements = changed`: a reason to check the implementation, not proof that it is wrong.

In the documented run, all **46** expected rows matched for v1, all **37** matched after the v3 rule change, and all **46** matched again after restoring the v1 binding and preparing and checking the implementation again. These are results for the walkthrough's fixture, not a guarantee about another model run or a different dataset. The generated reporting function itself does not call the model at runtime.

## Extract typed rows from documents

Structured Query handles a separate task: turning document text into rows that can be used in ordinary SQL.

| Interface | When to use it |
| --- | --- |
| `ai.llm_query_cursor` | Explore documents when you do not yet know the result columns. |
| `ai.llm_query` | Use a declared result schema in a SQL query. |
| Semantic foreign table | Expose a configured document source as a reusable SQL relation. |

After setting up the [synthetic invoice demo](examples/structured_query/README.md), you can aggregate extracted line items in PostgreSQL:

```sql
SELECT material, unit, SUM(quantity) AS total_quantity
FROM ai.invoice_items
GROUP BY material, unit
ORDER BY material;
```

The model extracts the quantities; PostgreSQL validates the returned structure, converts values to SQL types, and calculates the totals. Valid types do not prove that the values match the invoice. The foreign table in this example is created by the demo, not by the extension installation.

## Architecture

```mermaid
flowchart LR
    D["Developer and source material"] --> K["Knowledge Layer and versioned Skills"]
    K --> G["SQL preparation and model review"]
    K --> Q["Structured Query"]
    G --> T["ai_fdw transport"]
    Q --> T
    T --> M["Local or hosted model API"]
    G --> V["SQL draft and developer-run checks"]
    Q --> R["Typed rows in PostgreSQL"]
```

`ai_fdw.so` uses libcurl for outbound model traffic. A PostgreSQL foreign server defines the endpoint; a user mapping and configured privileges control which roles can use it. Redirects are rejected. `pgsql-http` remains an installation dependency. See the [security model](docs/security_model.md) before configuring access or choosing what data can be sent to a model.

## Quick start

1. Get the [0.4.9 release files](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.9) and verify the downloaded archive against the release's `SHA256SUMS`. The Docker archive is a **build context**, not a prebuilt image. The SQL ZIP does **not** contain `ai_fdw.so`.
2. Start a fresh [Docker](#docker) database or follow the [native installation](#installation) steps.
3. Choose an example:
   - **SQL development:** follow the [v0.4.9 monthly report walkthrough (Russian)](docs/ru/grs_monthly_report.md). It includes the input data, rule changes, and post-generation SQL checks.
   - **Document extraction:** use the [invoice demo scripts](examples/structured_query/README.md) and see the [Structured Query reference](docs/structured_query.md).
4. Configure an OpenAI-compatible model endpoint reachable **from PostgreSQL**, not just from your client. In Docker, `localhost` refers to the database container.

The monthly report walkthrough was run on PostgreSQL 17.12 on Linux. The [compatibility matrix](docs/compatibility.md) lists the PostgreSQL 17, 18 and 19 Docker builds tested with Structured Query for 0.4.9.

## Installation

On Linux, install the target PostgreSQL server's development headers and PGXS, a C toolchain, libcurl development files, and `pgsql-http` for the same PostgreSQL major version. Build and install from the release tag:

```sh
git clone --depth 1 --branch v0.4.9 https://github.com/alexsis71/postgresql-openai-release.git
cd postgresql-openai-release

# Point to the pg_config for the PostgreSQL installation you will use.
PG_CONFIG=/usr/lib/postgresql/17/bin/pg_config
make -C c PG_CONFIG="$PG_CONFIG"
sudo make -C c PG_CONFIG="$PG_CONFIG" install

EXTDIR="$("$PG_CONFIG" --sharedir)/extension"
sudo install -m 0644 extension/*.control extension/*.sql "$EXTDIR/"
```

Then run the following as an administrator in a **new database**:

```sql
CREATE EXTENSION ai_fdw CASCADE;
CREATE EXTENSION postgresql_openai;

SELECT extname, extversion
FROM pg_extension
WHERE extname IN ('ai_fdw', 'http', 'postgresql_openai')
ORDER BY extname;
```

Check that `ai_fdw` is **0.2.0** and `postgresql_openai` is **0.4.9**. An existing installation of the compatible `ai_fdw.so` library can use the SQL bundle without rebuilding the library.

## Docker

The release Dockerfile defaults to PostgreSQL 17. Run these commands from the unpacked `postgresql-openai-0.4.9-docker.tar.gz` build context or the root of the `v0.4.9` source checkout. Provide an absolute path to a password file and use a new, empty named volume.

```sh
docker build -t postgresql-openai:0.4.9 .
docker run -d --name postgresql-openai \
  --env POSTGRES_DB=ai_demo \
  --env POSTGRES_PASSWORD_FILE=/run/secrets/postgres_password \
  --mount type=bind,source=/absolute/path/to/postgres_password,target=/run/secrets/postgres_password,readonly \
  --mount source=postgresql-openai-data,target=/var/lib/postgresql/data \
  -p 127.0.0.1:5432:5432 postgresql-openai:0.4.9

docker exec postgresql-openai psql -U postgres -d ai_demo -c '\dx'
```

Run the last command after initialization completes. The entrypoint creates both extensions on first startup in `POSTGRES_DB`. It does not reinstall them in an existing volume. The data directory shown here is for PostgreSQL 17.

## Operational limits

- A working query, a positive model review, and agreement with a published total are different checks. Compare actual results with independent expectations for the rules you care about.
- A semantic foreign table can call the model during a scan. Separate scans, including a self-join, can result in separate requests. Explicit materialization can let a query reuse one result.
- Structured extraction needs a read-write transaction. It rejects read-only extraction before making a model request. Rolling back database changes cannot undo a completed external API call.
- Model extraction can be incomplete or inaccurate even when the response matches the requested schema. Review data access and the permitted model endpoint before sending source documents.

## Documentation and community

- **0.4.9:** [Monthly report walkthrough (Russian)](docs/ru/grs_monthly_report.md), [agent guide](AGENTS.md), [release notes](docs/release_notes.md).
- **Document extraction:** [Structured Query](docs/structured_query.md), [invoice demo](examples/structured_query/README.md), [read-only transactions](docs/read_only.md).
- **SQL development:** [Developer guide](docs/developer_guide.md), [warehouse walkthrough](docs/developer_guide_case_study.md), [moving from earlier versions](docs/migration_guide.md). Use the current `main` checkout for the corrected warehouse scripts. The original source tag predates these fixes.
- **Historical workflow (0.4.7):** [developer guide](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md) and [warehouse receipts case study](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide_case_study.md). The former `ai.skill_verification` API and mandatory verification receipts do not apply to 0.4.9.

Practical use cases, documentation corrections, and reproducible reports are welcome. See [Contributing](CONTRIBUTING.md), [Issues](https://github.com/alexsis71/postgresql-openai-release/issues), [Roadmap](ROADMAP.md), and [Security reporting](SECURITY.md).

[PostgreSQL License](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)
