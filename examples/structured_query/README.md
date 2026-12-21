# Structured Query with synthetic invoices

[По-русски](README.ru.md)

Install postgresql_openai 0.4.6 and ai_fdw 0.2.0 using the [release instructions](../../README.md#installation). Use a disposable database, an administrator with permission to install extensions and configure transport, and an OpenAI-compatible endpoint reachable **from PostgreSQL**. Supply the actual model ID and a base URL ending in `/v1`. When PostgreSQL runs in Docker, the endpoint must be reachable inside the container.

```sh
createdb structured_query_demo
psql -X -d structured_query_demo -v ON_ERROR_STOP=1 \
  -c 'CREATE EXTENSION ai_fdw CASCADE' -c 'CREATE EXTENSION postgresql_openai'
psql -X -d structured_query_demo \
  -v model_base_url=https://MODEL_HOST/v1 -v model_id=MODEL_ID \
  -f examples/structured_query/setup.sql
psql -X -d structured_query_demo -c \
  "SELECT answer, model, finish_reason FROM ai.llm('Reply briefly.', 'What is 2 + 2?', 'invoice_demo');"
```

The Docker entrypoint installs both extensions in its initial database. If you named it `structured_query_demo`, start with the setup command. For a container without a host psql connection, copy `examples/structured_query` into the container and use `docker exec … psql -U postgres -d structured_query_demo` with the container paths.

Setup runs once in a fresh database and creates a named server, a model profile, a mapping for the executing role, documents, two Skills and two foreign tables. Run the scripts as the same role. For real deployments, delegate only the required schema and table privileges, document visibility and column access, function execution and server usage, and provide a mapping for each role. See the [security model](../../docs/security_model.md).

For a provider that needs a bearer key, use HTTPS and load the key into a psql variable from your secret manager in a controlled administrator session. Avoid shell arguments, SQL history and statement logging for key provisioning. Run the following in that same session after setup, then clear the variable.

```sql
BEGIN;
SELECT ai_fdw.set_secret('invoice_demo_key', :'model_api_key', ARRAY[current_user::regrole]);
SELECT ai_fdw.bind_secret('invoice_demo_key', 'invoice_demo_api');
ALTER USER MAPPING FOR CURRENT_USER SERVER invoice_demo_api OPTIONS (ADD secret_ref 'invoice_demo_key');
COMMIT;
\unset model_api_key
```

## Run the four examples

```sh
psql -X -d structured_query_demo \
  -f examples/structured_query/cursor_demo.sql \
  -f examples/structured_query/typed_query_demo.sql \
  -f examples/structured_query/foreign_tables_demo.sql \
  -f examples/structured_query/materialization_demo.sql
```

1. The cursor extracts line items, then invoice numbers and delivery dates from the same two documents. The model determines the column names and types. Each cursor opens in its own transaction. `FETCH` reads the result already produced by the open call.
2. The typed query passes a JSON schema before generation. Match its types and order in the SQL `AS t(...)` declaration. The engine can detect a descriptor mismatch after an API call. The SQL examples show a detail query and a join and aggregation with a local materials table.
3. The foreign tables use `invoice-header@1` and `invoice-items@1`. They send requests through their declared server and select only `invoice_demo_en`. The two Russian invoices remain available as IDs 101 and 102 in `invoice_demo_ru`. Pass those IDs with Russian instructions to the cursor to try them separately.
4. `EXPLAIN (ANALYZE, VERBOSE)` executes both self-joins. Foreign Scan nodes can issue separate requests. The materialized CTE lets the two CTE scans reuse one extraction. In the measured example the API saw two requests for the direct join and one for the CTE. Use endpoint request logs or the counting mock to measure calls on your installation.

The expected English totals come from the printed invoice lines.

| Material | Unit | Total |
|---|---|---:|
| Aluminum | kg | 80 |
| Copper | kg | 35 |
| Sheet steel | kg | 170 |

Expected headers are `001 / 2026-12-01` and `002 / 2026-12-03`. Compare the extracted rows and aggregates with these independent values. The checks on types and document IDs do not establish completeness, factual accuracy or exact grounding. Results can vary by model even with the same API. The engine needs a READ WRITE transaction. `ROLLBACK` discards journal rows while completed HTTP requests remain externally visible.

Run [cleanup.sql](cleanup.sql) as the setup role to remove the demo configuration and data while preserving the database, extensions and transactional journal. Repeating setup reuses the two immutable published Skills only if their definitions match. For a dedicated disposable database, dropping it also removes the journal.
