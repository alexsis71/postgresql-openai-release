# Structured Query

[Русский](ru/structured_query.md)

The shared engine extracts structured data from documents through an LLM. It powers `ai.llm_query_cursor`, `ai.llm_query`, and semantic foreign tables.

## Documents

`ai.structured_document` stores `id`, `source`, `title`, `content`, `owner_oid`, `reader_oid`, and `sha256`. Row visibility follows ownership or membership in the reader role. The engine also checks access to the column values it sends to the model. [Security model](security_model.md)

## Model responses and validation

The model returns a JSON object with `columns` and `rows`. Each column definition specifies a name and a type. Supported types are `text`, `integer`, `bigint`, `numeric`, `boolean`, `date`, `timestamp`, `timestamptz`, and `jsonb`.

When the caller supplies a schema, the engine validates it before making the request and describes it in the prompt. PostgreSQL then checks the response structure, column names and uniqueness, supported types, row shape, value conversions, and whether returned document IDs belong to the requested set. The limits are 32 columns, 1,000 rows, and 1 MiB of structured response. The engine rejects incomplete responses whose finish reason differs from `stop`. The extension constructs the SQL, quotes identifiers, and passes data as a parameter.

## SQL interfaces

- `ai.llm_query_cursor(p_instruction, p_document_ids, p_profile, p_skill DEFAULT NULL)` returns a `refcursor`. Validation and type conversion finish before the cursor opens. Subsequent `FETCH` statements reuse its result. Keep the cursor in one transaction using explicit `BEGIN` and `COMMIT` when needed.
- `ai.llm_query(p_instruction, p_document_ids, p_profile, p_schema jsonb, p_skill DEFAULT NULL)` returns `SETOF record`. Provide a column definition list that matches the required schema. A mismatch with the SQL result descriptor is detected after generation and may cost one model call (IR11). The function is `VOLATILE` and `PARALLEL UNSAFE`.
- A semantic foreign table with `resource 'structured_query'` uses the same engine. The declared `SERVER` determines the transport destination (IR03).

## Interpretation and limits

The model interprets the task using applicable Skills and knowledge. Validation checks the shape and types of the result. Factual accuracy and completeness depend on the input and model. The instructions tell the model to return `NULL` for missing information and treat document contents as data.

## Run journal

`ai.llm_query_run` records timing, effective role, instruction, document IDs, snapshot hash, server, profile, model, model metadata, actual Skill and version, prompt and response hashes, result schema, row count, generated SQL, validation, finish reason, status, and `usage_id`. The journal excludes credentials, source contents, and the full prompt and response. Row-level security limits access by `effective_role`. The `usage_id` links the record to `ai.llm_usage`.

Only the trusted Structured Query path writes journal events (IR08). The snapshot hash reflects the input actually sent, and the Skill version reflects the resolved `name@version` reference (IR12). `COMMIT` preserves the journal. `ROLLBACK` rolls it back while an external API request remains completed. In a read-only transaction Structured Query returns SQLSTATE `25006` before contacting the model. Plain EXPLAIN still works. [Read-only transactions](read_only.md)

See the [invoice demo](../examples/structured_query/README.md) for profile setup, typed rows and expected totals.
