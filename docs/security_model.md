# Security model

[Русский](ru/security_model.md)

## Transport and outbound requests

- Model API requests use the controlled libcurl path in `ai_fdw.so` through `ai_fdw._http_request`. The transport disables redirects with `CURLOPT_FOLLOWLOCATION=0` and `CURLOPT_MAXREDIRS=0`. It returns SQLSTATE `58000` for redirects and sends zero requests to the `Location` destination.
- The transport requires `ai_fdw.so` and fails before a network request when the library is unavailable. pgsql-http remains a compatibility dependency. Unprivileged roles lack direct access to its schema and functions.
- The foreign server's `base_url` fixes the API destination. Request parameters cannot replace it. The operator controls outbound network access separately.
- The effective role comes from the session's role setting or `session_user`, including after `SET ROLE` or `RESET ROLE`. Transport functions check the original role even when running as `SECURITY DEFINER`.
- The caller needs `USAGE` on the foreign server. The transport selects a user mapping for the effective role. A failed authorization through a personal mapping does not fall back to public credentials. Public mappings require `allow_public_mapping=true`.
- HTTP error codes are normalized to a short, safe token for diagnostics. The libcurl path limits response size.

## Secrets (IR01)

- `ai_fdw.secret` stores keys referenced by `secret_ref`. Keys are excluded from logs, diagnostics, and responses.
- `ai_fdw.bind_secret` binds a secret to a specific server and endpoint. A different server or a changed endpoint is denied before HTTP.
- An empty `allowed_roles` denies use until an administrator explicitly assigns access. Creating or altering a user mapping by itself does not grant use of the secret.
- Profile migration by `ai.attach_profile_server` preserves the original allowlist and binds the secret to the profile's server.

## Documents and journal (IR08)

- Row visibility for `ai.structured_document` follows ownership or membership in the role identified by `reader_oid`.
- Application roles lack direct `INSERT`, `UPDATE`, and `DELETE` on `ai.llm_query_run`. The trusted Structured Query path calls `_sq_record_run` and `_sq_set_status`. Those helpers are closed to `PUBLIC`.
- The engine builds its own document snapshot. It checks the effective caller's `SELECT` privilege on every field sent to the model (`id`, `title`, and `content`) and applies the owner or reader predicate. A missing privilege results in denial before HTTP. The engine has no caller-supplied snapshot parameter.
- Journal fields such as role, server, Skill version, usage ID, hashes, and row count come from the actual call and result. RLS on `effective_role` limits which rows the caller can see. `source_sha256` hashes the exact snapshot sent, and `usage_id` refers to that call. The journal excludes credentials, full documents, the full prompt, and the full response.
- `COMMIT` preserves the journal and `ROLLBACK` discards it. A rollback cannot undo a completed external request. Structured Query returns `25006` before the model call in a read-only transaction. [Read-only transactions](read_only.md)

## Foreign tables

- Foreign tables are read-only and use serial scans.
- The declared `SERVER` determines where a semantic foreign table sends the extraction request (IR03). The engine is fixed (IR07).
- A view over a foreign table does not grant the caller privileges on the foreign server. The caller still needs server access.
- Structured Query delegation (IR04) requires `EXECUTE` on the public interfaces and their required helper functions, document `SELECT` privileges subject to row visibility, server `USAGE`, and a user mapping.

## Skills and drafts

Separate authority to publish a Skill, change its binding, and create objects in the target schema. Restrict write access to bindings and draft tables. The demo grants are for a disposable database. Review SQL and test the result inside a transaction before commit. Model review provides no independent guarantee of business correctness.
