# postgresql_openai 0.4.6

[Русская версия](ru/release_notes.md)

- Structured Query returns SQLSTATE `25006` in read-only transactions before the first HTTP request. This applies to cursors, table functions, and semantic foreign tables.
- Plain EXPLAIN remains available. With the required privileges, read-only transactions can still use `/models`, standalone Review, embeddings, and diagnostics.
- The SQL package contains a fresh installation script and a direct upgrade from 0.4.5. The Docker archive builds the ai_fdw 0.2.0 transport from source.

On PostgreSQL 17.12, 34 checks passed on a fresh install, 34 passed after upgrade, and 108 regression checks passed. The mock API recorded zero HTTP requests for rejected operations.

[Installation](../README.md) · [Migration](migration_guide.md) · [Read-only transactions](read_only.md)
