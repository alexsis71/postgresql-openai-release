# Read-only transactions

[Русская версия](ru/read_only.md)

Structured Query records results in `ai.llm_query_run` within the same transaction.
`ai.llm_query_cursor`, `ai.llm_query`, and semantic foreign tables therefore require a
read-write transaction. Starting with `postgresql_openai` 0.4.6, an extraction in a
read-only transaction returns SQLSTATE `25006` before contacting the model API.
Plain EXPLAIN works in read-only transactions. EXPLAIN ANALYZE checks the mode when
a scan actually runs. Prepared statements check the mode at execution.

The same early rejection applies to function and view generation
(`prepare_func`, `prepare_view`, `make_func`, and `make_view`), catalog initialization,
persistent `chat`, and generation of knowledge proposals from artifacts. The last
operation can save eligible suggestions after the model responds.

With the required privileges, read-only transactions can use stateless `ai.llm`,
standalone `review_function`, optimization from an estimated plan, embeddings,
diagnostics, and either the SQL API or foreign table for `/models`. These operations
skip optional `ai.llm_usage` records in read-only transactions.

ROLLBACK after an HTTP request reverses the PostgreSQL writes. The external service
has already received the request, which the PostgreSQL transaction cannot undo.

Install the 0.4.6 extension files and run
`ALTER EXTENSION postgresql_openai UPDATE TO '0.4.6';` to upgrade from 0.4.5.
Keep the existing `ai_fdw` 0.2.0 SQL and binary.