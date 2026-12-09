# Developer Guide — postgresql_openai 0.4.5

[Русская версия](ru/developer_guide.md)

The English examples use English comments and model prompts. Sample documents and search terms retain their original wording so full-text search examples work with the same data. The invoice fixtures under `demo/` and trusted verification tools under `scripts/` are in the source repository.

Developer guide: how to install the extension, connect a model, upload documents, publish a Skill, safely create SQL objects, and extract structured data from documents. All signatures are verified against `sql/install_*.sql` version 0.4.5. Starting from 0.3.x, all calls to external model APIs go through a unified transport `ai_fdw` 0.2.0 (FOREIGN SERVER + USER MAPPING); direct HTTP calls from `postgresql_openai` have been removed. HTTP egress is performed via a controlled libcurl path in `ai_fdw.so` (redirects are rejected), therefore **`ai_fdw.so` is mandatory for the transport**.

See the [installation instructions](../README.md), [Unified Skills examples](../examples/unified_skills/skills.sql), and the [warehouse case study](developer_guide_case_study.md).

See also [Structured Query](structured_query.md), the [security model](security_model.md), and the [migration guide](migration_guide.md).

[Practical case from business request to verified SQL](developer_guide_case_study.md)

## 1. What the extension does

`postgresql_openai` is a PostgreSQL 17 extension. It provides SQL access to an OpenAI-compatible API and builds a semantic contract layer on top of it. Simply put: the model responds and generates SQL inside the database, while domain rules and independent verification restrict what can be applied. Starting from 0.4.x, the extension also extracts structured data from unstructured documents: the model interprets the instruction, while PostgreSQL types, computes, and validates the structured result.

Capabilities:

- **Unified transport `ai_fdw`** — all calls to model APIs (complete / models / embeddings / diagnostics) use the libcurl transport in `ai_fdw`. The package retains `pgsql-http` as a compatibility dependency. The connection is defined by a FOREIGN SERVER, credentials are provided by a USER MAPPING for the effective role with a reference to a secure secret storage. `postgresql_openai` depends on `ai_fdw` and contains no direct HTTP calls. See [ai_fdw architecture](security_model.md).
- **LLM client** (`ai.llm`, `ai.chat`) — response generation via the unified transport.
- **Catalog and snapshots** — the model sees only the allowed schema context (`ai.catalog_snapshot`).
- **SQL object generation** — `make_func`/`make_view` create the object immediately; `prepare_func`/`prepare_view` prepare a draft that is applied only after independent verification.
- **Structured Query** — table extraction from documents: `ai.llm_query_cursor` (dynamic schema), `ai.llm_query` (typed `SETOF record` for SELECT/JOIN), and semantic foreign tables. A common engine validates and types rows on the PostgreSQL side; the log is `ai.llm_query_run`. See [Structured Query Engine](structured_query.md).
- **Unified Skills** — a registry of domain rules (`ai.skill`), bindings to goals (`ai.skill_binding`), and independent verification evidence (`ai.skill_verification`). Skills are also used during data extraction (source interpretation rules).
- **Knowledge Layer** — external documents (artifacts), full-text search, and knowledge suggestions (`ai.artifact*`, `ai.knowledge_chunk`, `ai.knowledge_proposal`).
- **PostgreSQL RAG** — a corpus of official PostgreSQL documentation for generation and optimization (`ai.postgres_doc_chunk`, `ai.doc_embedding_profile`).

### 1.1 Two Generation Paths

The core idea of the extension is to separate free-form creativity from controlled changes.

| Path | When to Use | What Happens |
| --- | --- | --- |
| Direct (`make_*`) | Goals without a formal policy: demo objects, one-off tasks | The model generates SQL, and the object is created immediately |
| Controlled (`prepare_*` → validation → `apply_draft`) | Goals with a formal Skill: production functions and views | A draft is saved, a trusted executor validates it, and application requires a current `PASS` |

The controlled path looks like this:

```text
запрос → prepare_func/prepare_view → черновик (draft_id)
       → scripts/unified_verify.py --draft <id> → свидетельство PASS
       → apply_draft(<id>) → готовый объект
```

A domain fact can be **proposed** (`proposed`) or **confirmed** (`confirmed`). Decisions from the formal contract are additionally secured by an independent validation package. When changing such a decision, publish a new version of the Skill with the appropriate package and switch the binding — the old version will remain in the registry.

### 1.2 Separation of Processing Routes

SQL generation and data extraction from documents are different routes. Do not mix them: if the source structured data is already in PostgreSQL, do not pass it to the model for computations that can be performed by SQL. The model is responsible for understanding and interpretation; PostgreSQL is responsible for typing, computation, access, and independent validation.

| User Request | Route |
| --- | --- |
| Calculate material receipts based on DB data | `ai.prepare_view` / `ai.prepare_func` + independent SQL validation |
| Create a calculation function | `ai.prepare_func` / `ai.make_func` |
| Validate an existing function | `ai.review_function` |
| Get a domain explanation | `ai.chat` + Knowledge + Skills |
| Extract line items from text invoices (one-off, schema unknown) | `ai.llm_query_cursor` |
| Extract line items for subsequent JOIN / aggregation (schema known) | `ai.llm_query` |
| Regularly access external documents as a table | semantic FOREIGN TABLE |
| Get available models | FDW `/models` (`ai.available_models`) |

The controlled SQL generation path (`prepare_*` → validation → `apply_draft`) is described in 1.1 and scenarios 7.2–7.3. Data extraction from documents is covered in section 6.8 and scenario 7.7; it does not create SQL objects and does not require a `unified_verify.py` certificate, but it undergoes structural validation and typing on the PostgreSQL side.

### 1.3 How to Read This Guide

| Task | Section |
| --- | --- |
| Install and make the first call | 2. Quick Start |
| Understand the terminology | 3. Core Concepts |
| Configure profiles, GUCs, demos | 4. Installation and Configuration |
| View `ai` schema tables | 5. Utility Objects |
| Find a function signature | 6. API Reference |
| Extract data from documents | 6.8 Structured Query, 7.7 |
| Walk through a scenario step-by-step | 7. Step-by-Step Scenarios |
| Understand an error | 8. Diagnostics |
| Run validation or build | 9. Developer Scripts |

## 2. Quick Start

The minimal path from a clean database to the first model response. Steps 1–4 are performed by the administrator, step 5 — by the working role.

**Step 1. Install extensions.** The server requires `pgsql-http` for the same PostgreSQL version. Copy `ai_fdw.control`, `postgresql_openai.control`, and versioned SQL from the build packages to `$(pg_config --sharedir)/extension`, then in the target database (order matters: transport first):

```sql
CREATE EXTENSION ai_fdw CASCADE;        -- installs http (pgsql-http)
CREATE EXTENSION postgresql_openai;     -- requires ai_fdw
SELECT extname, extversion FROM pg_extension
WHERE extname IN ('ai_fdw', 'postgresql_openai') ORDER BY extname;
```

Expected result: `ai_fdw 0.2.0` and `postgresql_openai 0.4.5`. Updating an existing installation — `ALTER EXTENSION postgresql_openai UPDATE TO '0.4.5';` (backup first); profiles without `server_name` are automatically attached to FOREIGN SERVER. Details — in the [installation instructions](../README.md) and [migration guide](migration_guide.md). **Build and install `ai_fdw.so`** (`make -C c && make -C c install`, PGXS + libcurl-dev) before `CREATE EXTENSION ai_fdw`: HTTP transport and FDW Handler reside in this library; without it, ai_fdw installation fails before network access.

**Step 2. Deploy the demo database** (from the root of the release repository):

```text
createdb knowledge_layer_demo
psql -d knowledge_layer_demo -f examples/release/install_demo.sql
psql -d knowledge_layer_demo -f examples/release/check_demo.sql
```

`install_demo.sql` creates schemas `material`, `service`, `reporting`, `draft_author`, synthetic data, demo Skills, and catalog snapshots. `check_demo.sql` verifies the installation without calling the model and rolls back temporary records.

**Step 3. Connect the model.** The API address must be accessible to the **PostgreSQL server**, not your client:

```text
psql -d knowledge_layer_demo -v model_base_url="http://MODEL_HOST:8000/v1" -v model_id="MODEL_ID" -f examples/release/configure_demo_model.sql
```

The script registers profile `knowledge_demo` and enables `knowledge_text` for it (access to user materials). For an HTTPS provider with a key, see scenario 7.1. Set the password for role `knowledge_author` using the `\password knowledge_author` command in psql if you connect via password.

**Step 4. Check the environment:**

```sql
SELECT * FROM ai.check_environment();
```

Expected result: five rows (`http_available`, `http_installed`, `model_profiles`, `catalog_snapshots`, `embedding_profile`) with `ok = true` for the first four. `embedding_profile` may be `false` — then hybrid documentation search works as regular full-text search.

**Step 5. Make the first call** in session `knowledge_author`:

```sql
SET ai.model_profile = 'knowledge_demo';
SELECT answer, model, finish_reason FROM ai.llm(NULL, 'Reply with one word: ready.');
```

Expected result: one row with the model response, model name, and `finish_reason = 'stop'`. If the response is truncated (`finish_reason = 'length'`) — see section 8.

Next: dialogs and materials — scenarios 7.4–7.5, SQL generation — 7.2–7.3.

## 3. Core Concepts

A short glossary. These terms appear in all sections.

| Term | Description |
| --- | --- |
| Model Profile | A record in `ai.model_profile`: API address, model ID, limits, optional link `server_name` to the transport FOREIGN SERVER. The session selects a profile via `SET ai.model_profile` or the `p_profile`/`profile` parameter |
| Transport Core (`ai_fdw`) | A separate extension for unified transport: connection, HTTP, authorization, centralized error handling. Does not contain application prompts or Skills |
| FOREIGN SERVER | Configuration of an external API in `ai_fdw` (`base_url`, timeouts, PUBLIC mapping policy). The profile references the server via `server_name` |
| USER MAPPING | Binding of the effective role to a secret reference (`secret_ref`) in the secure storage `ai_fdw.secret`. Selected by the effective role (correct after `SET ROLE`/`RESET ROLE`) |
| Structured Query | Extraction of typed rows from documents via LLM: common engine + three interfaces (cursor, `SETOF record`, external table). Validation and typing are performed on the PostgreSQL side |
| Document (`structured_document`) | A record in `ai.structured_document` (`id`, `source`, `title`, `content`, `owner_oid`, `reader_oid`, `sha256`); RLS based on owner/reader role. Source for Structured Query |
| Query Log (`llm_query_run`) | Transactional log of Structured Query executions: schema, row count, `executed_sql`, prompt/response/source fingerprints, status. Keys and document contents are not written |
| Semantic External Table | FOREIGN TABLE with `resource 'structured_query'`: rows are extracted by the model from a fixed document source according to Skill rules |
| Catalog | Schema metadata (tables, columns, types) that the model sees during generation |
| Catalog Snapshot | A fixed copy of the catalog (`ai.catalog_snapshot`). Created by `ai.init_catalog`. Required for Skills with `requires_snapshot` and for discrepancy checks |
| Skill | A published version of domain rules: description, instructions, catalog objects, SQL examples. Name in kebab-case, version is an integer. Reference format `name@version` |
| Formal Skill (Unified) | Skill with fields `unified` and `verification`: mandatory decisions, confirmed facts, and a link to an independent verification package |
| Binding | A record in `ai.skill_binding`: which Skill version is active for a schema or a specific object. Exact binding takes precedence over schema-level binding; one formal Skill per target |
| Fact | A domain decision in a Skill. `proposed` is a draft proposal, `confirmed` is confirmed knowledge (maximum one per decision in scope) |
| Draft | A record in `ai.generation_draft`: generated SQL with status `prepared`. Applied via `apply_draft`, rejected via `invalidated` |
| Independent Verification | A trusted executor (`scripts/unified_verify.py`) compares the draft with the verification package and writes a certificate to `ai.skill_verification` |
| Certificate | A record with `subject_sha256` (DDL + policies fingerprint), verdict, and list of checks. `PASS` is valid only as long as the DDL and binding remain unchanged |
| Managed Target | An object to which a formal Skill is bound. For it, `apply_draft` requires an up-to-date `PASS` |
| Artifact (Material) | An external document in `ai.artifact` with versions (`ai.artifact_version`). The owner manages access for the reader and the model |
| User RAG | Search over user materials. Enabled by `ai.knowledge_rag = on`, the profile must have `knowledge_text`, the material owner must allow passing it to the model |
| System RAG | Search over the technical corpus: PostgreSQL documentation and schema objects. Selected separately from User RAG |
| Knowledge Proposal | A record in `ai.knowledge_proposal`: facts extracted from materials, awaiting confirmation by the owner |
| Text Wrappers | Functions `*_text`: format the result for psql and DBeaver, where tabular values are inconvenient to read |

## 4. Installation and Configuration

### 4.1 Delivery Options

- **Extension**: files `extension/ai_fdw.control`, `extension/postgresql_openai.control` and versioned SQL from build packages — in `$(pg_config --sharedir)/extension`, then `CREATE EXTENSION ai_fdw CASCADE; CREATE EXTENSION postgresql_openai;` (requires `pgsql-http` of the same PostgreSQL version; `ai_fdw` pulls it in via cascade). Update — `ALTER EXTENSION postgresql_openai UPDATE TO '<версия>';` with automatic profile attachment to servers. Order and dependencies: `postgresql_openai → ai_fdw → http`, no circular dependencies.
- **C-library `ai_fdw.so` (mandatory)**: controlled libcurl HTTP transport and read-only FDW Handler are built from `c/` (PGXS + libcurl-dev) and installed as `ai_fdw.so` (`make -C c && make -C c install`). Without it, `CREATE EXTENSION ai_fdw` fails before network access; NO HANDLER mode without HTTP is not supported. In the source repository, `scripts/build_ai_fdw.py` builds the SQL package. Use `--upgrade-from` to include an upgrade script.
- **Script-based installation from sources**: first the transport (`psql -f sql/install_ai_fdw.sql`), then as administrator sequentially `psql -f sql/install_catalog.sql`, `psql -f sql/install_knowledge.sql`, `psql -f sql/install_structured_query.sql` and, for operation in psql/DBeaver, `psql -f sql/install_interactive.sql`. Only `scripts/build_extension.py` binds files `postgresql_openai` together (for the ready-made release package and `CREATE EXTENSION`); the transport builds `scripts/build_ai_fdw.py`. The technical optimizer corpus is loaded separately via `sql/install_query_optimization_corpus.sql`.
- **Adoption** of script-based installation as an extension — `sql/adopt_script_install.sql` according to the manifest `sql/gen_adoption_manifest.sql`; verification — `sql/check_extension_adoption.sql`.
- **Extension package** is built by `scripts/build_extension.py` from a fixed commit.

### 4.2 Demo Database and Test Environments

Demo database: `examples/release/install_demo.sql` (schemas `material`, `service`, `reporting`, `draft_author`, seeds, demo Skills, catalog snapshots), `check_demo.sql`, `configure_demo_model.sql` (profile `knowledge_demo`). Demo roles: `knowledge_author` (LOGIN) and `knowledge_reader` (NOLOGIN); privileges — `examples/knowledge_layer/grant_interactive_demo.sql`, `grant_material_demo.sql`, `interactive_test_grants.sql`.

For a demo database installed from release files, use profile `knowledge_demo` — it is created by [configure_demo_model.sql](../examples/release/configure_demo_model.sql). Profile `knowledge_demo_flash_next` is configured separately on the live stand `knowledge_layer` (port 55425, see [INTERACTIVE.md](developer_guide_case_study.md)); it is not included in the release delivery.

Research stand `synthetic_lab/` (port 5433, database `semantic_lab`) is intended for domain reconnaissance and demonstrations; the isolated executor is `benchmark/synthetic/run.py`. Stand results are observations, not approved contract expectations.

### 4.3 Session Settings (GUC)

Settings are specified via `SET` and apply to the current session. Default values are indicated where they are fixed in SQL.

| Setting | Purpose |
| --- | --- |
| `ai.model_profile` | default model profile name for calls without explicit `p_profile` (default `default`) |
| `ai.reviewer_profile` | profile for LLM review: `review_function` and review step during generation. Sufficiency assessment and knowledge suggestions use `ai.model_profile` |
| `ai.knowledge_rag` | `on` enables User RAG for supported operations if the profile has `knowledge_text` and the material owner allowed model transmission. Disabled by default. System RAG is selected separately |
| `ai.knowledge_warning_threshold` | context insufficiency warning threshold, e.g. `'0.8'` (default value — 0.8) |
| `ai.knowledge_vision_profile` | image-capable profile for artifact recognition |
| `ai.postgres_docs_rag`, `ai.postgres_docs_search` | usage of the PostgreSQL documentation corpus; search mode `fts` (default) or `hybrid` |
| `ai.chat_catalog_mode`, `ai.function_catalog_mode`, `ai.review_catalog_mode` | catalog selection mode for dialogue, generation, review |
| `ai.catalog_include_extensions` | whether to include extensions in the catalog snapshot (default `off`) |
| `ai.enable_thinking` | sets `chat_template_kwargs.enable_thinking` with priority over the profile value |
| `ai.reasoning_effort` | sets the corresponding top-level field. Model-specific parameters, e.g. Hy4 Flash `no_think`, are set in `request_options` of the profile |

The query completion timeout is stored in `ai.model_profile.timeout_ms`. The connection timeout is set by the transport.

## 5. Internal Objects and Entities

The main objects reside in the `ai` schema. Working roles are granted `USAGE` on the schema and the necessary privileges on functions and data. Internal records are written by the extension or a trusted role. The location of `http` objects depends on the installation method.

`ai._*` functions are internal and outside compatibility guarantees; the public API consists of the functions in section 6 and the `*_text` wrappers.

### 5.1 Models and Usage

| Object | Content | Populated by |
| --- | --- | --- |
| `ai.model_profile` | OpenAI-compatible API profile: `profile`, `endpoint` (http/https), `model`, `max_tokens`, `timeout_ms`, `max_context_length`, `request_options`, `requires_api_key`, `response_language` (optional hint about response language), `server_name` (link to the FOREIGN SERVER for `ai_fdw` transport); flags `knowledge_text`, `knowledge_vision` | administrator via `ai.register_model_profile` (server is attached automatically) |
| `ai.model_profile_secret` | API key for the profile and `allowed_roles[]`; inaccessible to working roles, excluded from logical `pg_dump` | administrator via `ai.set_model_api_key` |
| `ai.llm_usage` | Call log: entry point, profile, model, tokens, latency, message size | system |
| `ai.doc_embedding_profile` | Embedding endpoint for hybrid documentation search (single row `default`) | administrator / scripts |

After restoring from a logical dump, keys and their role lists are reconfigured: a profile without a key returns an error instead of requesting a model without authorization.

### 5.2 Catalog

| Object | Content | Populated by |
| --- | --- | --- |
| `ai.catalog_snapshot` | Schema snapshot: `schema_name`, `metadata` (tables, columns, types), `sample_manifest`, `profile`, `model`, `synopsis`, `captured_at` | `ai.init_catalog` |

### 5.3 Skills and Checks

| Object | Content |
| --- | --- |
| `ai.skill` | Published versions: `name` (`^[a-z0-9]+(-[a-z0-9]+)*$`), `version`, `description`, `instructions`, `catalog_objects[]`, `sql_examples` (jsonb array), `requires_snapshot`; extended Unified layers carry `unified` and `verification` fields in the published JSON |
| `ai.skill_binding` | Which version is active for an object: `target_schema`, `target_function` (empty — entire schema), `skill_name`, `skill_version`. Exact binding takes precedence over schema-level; one formal Skill per target |
| `ai.skill_verification` | Trusted executor attestation for a draft: `subject_sha256`, `verdict` (`PASS`/`FAIL`/`INCONCLUSIVE`/`UNSUPPORTED`/`ERROR`), `checks[]`. The author role reads but does not write |
| `ai.interactive_skill_draft` | Drafts of text wrapper Skills: `owner_oid`, `draft` (jsonb) |

### 5.4 SQL Object Generation

| Object | Content |
| --- | --- |
| `ai.function_generation` | Generation history: target, `signature`, `ddl`, `assumptions`, generator provenance (`generator_profile`, `generator_model`, `generator_prompt_sha256`, `catalog_sha256`), `applied_skills[]`, `review` |
| `ai.generation_draft` | Draft: `object_kind` (`function`/`view`), target, `ddl`, `status` (`prepared` → `applied`; `invalidated`), `schema_fingerprints`, `catalog_selection`, `documentation_sources`, `report_contract`, link to `generation_id`. For a managed target, `apply_draft` requires a current `PASS` based on exact DDL and current binding |

### 5.5 Dialog

| Object | Content |
| --- | --- |
| `ai.conversation` | dialogs with `owner_name`, `title`, `turn_count`; RLS (enabled and `FORCE`) |
| `ai.message` | messages `role` (`user`/`assistant`), `position`, `content`, `knowledge_sources` (links to sources without raw text). Message visibility takes into account permissions on the dialog and sources |

The dialog history for the model includes responses with user materials only if the owner has permitted the transfer of these materials to the model (`model_access`). When compressing the dialog (`compact_conversation`) and extracting a Skill draft (`draft_skill`), such responses are always skipped — the Skill should not inherit private materials.

### 5.6 Knowledge Layer

| Object | Content |
| --- | --- |
| `ai.artifact` | document: `owner_oid`, `reader_oid`, `model_access`, `latest_version`, `current_version`, `active_run`; RLS |
| `ai.artifact_version` | version: `name`, `format`, `content` (up to 16 MiB), `sha256` (generated), `metadata` |
| `ai.artifact_binding` | link between document and schema/object (`schema_name`, `object_name`) |
| `ai.artifact_processing` | processing runs: `processor`, `status` (`ready`/`stored`/`requires_vision`/`failed`), `detail` |
| `ai.knowledge_chunk` | search fragments of the run: `ordinal`, `locator`, `content`, `search_vector` (configs `simple`+`russian`+`english`) |
| `ai.knowledge_proposal` | knowledge suggestions from materials: `sources`, `draft`, `suggestions[]` |

All Knowledge Layer tables are under RLS; access to the source, fragments, and protected history records is determined by the owner via `ai.set_artifact_access`.

### 5.7 Roles

- `knowledge_author` — working author: dialogs, drafts, materials, text wrappers; reads evidence, does not write it.
- `knowledge_reader` — reading available materials and statuses in the demo. Reprocessing remains with the author.
- Administrator (`postgres`) — profiles, keys, snapshots, installation.
- Trusted executor — external role/process `scripts/unified_verify.py`, writes `ai.skill_verification`.

### 5.8 Structured Query and Transport

| Object | Content | Populated by |
| --- | --- | --- |
| `ai.structured_document` | document for extraction: `id`, `source`, `title`, `content`, `owner_oid`, `reader_oid`, `sha256`; RLS (read by owner or member of role `reader_oid`) | document owner; demo — `demo/demo_documents.sql` |
| `ai.llm_query_run` | transactional log of runs: `run_id`, `created_at`, `duration_ms`, `effective_role`, `instruction`, `document_ids`, `source_sha256`, `server_name`, `profile_name`, `model`, `skill_id`/`skill_version`, `prompt_sha256`, `response_sha256`, `result_schema`, `row_count`, `executed_sql`, `validation_status`, `finish_reason`, `status`, `usage_id`. Keys, document contents, full prompt, and response are not written; access is restricted by RLS via `effective_role` | system |
| `ai_fdw.secret` | secure key storage by reference (`secret_ref`); inaccessible to worker roles, keys do not appear in logs or diagnostics | administrator via `ai_fdw.set_secret` / `ai.attach_profile_server` |
| FOREIGN SERVER / USER MAPPING | configuration of the external API and binding of the effective role to the secret; standard PostgreSQL objects (`pg_foreign_server`, `pg_user_mapping`) | administrator; profile is attached via `ai.attach_profile_server` |

The `ai.llm_query_run` log is linked to `ai.llm_usage` via `usage_id`; Generation Provenance is preserved. `COMMIT` saves the record, `ROLLBACK` rolls it back, but a transaction rollback does not cancel the completed external API call — the log is not positioned as an independent audit of all provider interactions. The `opened` status indicates successful cursor opening but does not confirm the completeness of client-side reading or the semantic correctness of the result.

## 6. API Reference

For `ai.llm` and `ai.chat`, the `p_profile` parameter overrides the session profile `ai.model_profile`. For reviews and individual knowledge operations, the profile and settings of the corresponding operation apply. The text wrappers `*_text` format results for psql and DBeaver. Knowledge Layer functions working with `SECURITY DEFINER` check access within the API.

What to choose for the task:

| Task | Function |
| --- | --- |
| One-off question without history | `ai.llm` |
| Dialogue with history and sources | `ai.chat` |
| Create an object without a formal policy | `ai.make_func` / `ai.make_view` |
| Prepare a managed object | `ai.prepare_func` / `ai.prepare_view` → check → `ai.apply_draft` |
| Upload a file from psql | `ai.add_artifact` (via `\lo_import`) |
| Upload text from DBeaver | `ai.import_artifact_text` |
| Build only the index | `ai.index_artifact` |
| Index + knowledge suggestions | `ai.process_artifact` |
| Reprocess from scratch | `ai.reprocess_artifact` |
| Find fragments | `ai.search_knowledge` |
| Rule from a dialogue | `ai.draft_skill` → `ai.publish_skill` |
| Rule from materials | `ai.draft_skill_from_artifacts` → `ai.accept_knowledge_proposals` → `ai.publish_skill` |
| Extract a table from documents (schema unknown) | `ai.llm_query_cursor` |
| Extract a table of a specified structure for SELECT/JOIN | `ai.llm_query` |
| Access documents as an external table | semantic FOREIGN TABLE (`resource 'structured_query'`) |
| Get a list of models / transport diagnostics | `ai_fdw.models` / `ai_fdw.diagnostics` |

### 6.1 Environment and Profiles

```sql
ai.check_environment(p_network boolean DEFAULT false)
    RETURNS TABLE(check_name text, ok boolean, detail text)
```
Checks: `http_available`, `http_installed`, `model_profiles`, `catalog_snapshots`, `embedding_profile`. With `p_network => true`, the function performs a GET request to `/models` for each profile and to the embeddings endpoint. For these probes, any response with status code 200–499 (including `401` and `404`) indicates that the HTTP node is responsive. To verify the key and model, perform an actual call to `ai.llm` or `ai.chat`.

```sql
ai.register_model_profile(p_base_url text, p_profile text DEFAULT NULL) RETURNS text
ai.register_model_profile(p_base_url text, p_profile text, p_model_id text) RETURNS text
ai.set_model_api_key(p_profile text, p_api_key text, p_roles regrole[] DEFAULT NULL) RETURNS void
ai.set_model_profile_roles(p_profile text, p_roles regrole[]) RETURNS void
```
Two-argument registration defines the model via `/models` (when the server provides exactly one model); three-argument registration preserves the specified `model_id` without a network call. Repeated calls change the address/ID while preserving limits and flags. `set_model_api_key` with `NULL` removes the key and closes the profile before installing the new one; without the third argument, the role list is preserved. The key is not included in request parameters or the `ai.llm_usage` log. Keys require a canonical HTTPS endpoint `/v1/chat/completions` without redirects.

### 6.2 Catalog

```sql
ai.init_catalog(p_schema text DEFAULT 'public', p_samples jsonb DEFAULT '{}',
                p_sample_rows integer DEFAULT 3, p_profile text DEFAULT NULL) RETURNS bigint
ai.catalog_drift(p_schema text DEFAULT 'public') RETURNS jsonb
ai.explain_generation(p_object text)
    RETURNS TABLE(generation_id bigint, created_at timestamptz, object_kind text,
                  signature text, description text, applied_skills text[], review jsonb)
ai.search_postgres_docs(p_query text) RETURNS jsonb
```
`init_catalog` captures schema metadata and returns a snapshot ID. Sample rows are passed only from objects specified in `p_samples` (no more than 8 tables, `p_sample_rows` from 1 to 5). A snapshot is mandatory for Skills with `requires_snapshot`. `catalog_drift` compares the schema with the latest snapshot; in case of divergence, an independent check may return `INCONCLUSIVE`. `explain_generation` displays the latest function generation by full signature (a trailing `RETURNS ...` is allowed) or views by `схема.имя`.

### 6.3 Function and View Generation

```sql
ai.make_func(p_name text, p_description text)
    RETURNS TABLE(signature text, ddl text, assumptions jsonb, applied_skills text[])
ai.prepare_func(p_name text, p_description text, p_replace boolean DEFAULT false)
    RETURNS TABLE(draft_id bigint, signature text, ddl text, assumptions jsonb,
                  applied_skills text[], review jsonb)
ai.make_view(p_name text, p_description text)
    RETURNS TABLE(view_name text, ddl text, assumptions jsonb, applied_skills text[])
ai.prepare_view(p_name text, p_description text, p_replace boolean DEFAULT false)
    RETURNS TABLE(draft_id bigint, view_name text, ddl text, assumptions jsonb,
                  applied_skills text[], review jsonb)
ai.apply_draft(p_draft_id bigint)
    RETURNS TABLE(draft_id bigint, status text, signature text, detail text)
ai.export_candidate(p_generation_id bigint) RETURNS TABLE(candidate_sql text, provenance jsonb)
ai.export_draft(p_draft_id bigint)         RETURNS TABLE(candidate_sql text, provenance jsonb)
```
`make_*` create the object immediately for targets without a formal policy. For managed targets, use `prepare_*`. If the request is ready for generation, `prepare_*` returns a draft ID and preserves SQL provenance information. When `needs_clarification` or `conflict` occurs, the ID equals `NULL`: status and reasons are available in `assumptions` and in text wrappers. For a managed target, `apply_draft` requires a current `PASS` for the exact SQL and current binding; without evidence, `verification_required` is returned. `export_*` return the SQL and its provenance data.

### 6.4 Review and Optimization

```sql
ai.review_function(p_function regprocedure, p_description text DEFAULT NULL,
                   p_profile text DEFAULT NULL) RETURNS jsonb
ai.optimize_query(p_query text, p_goal text DEFAULT NULL, p_profile text DEFAULT NULL)
    RETURNS TABLE(plan jsonb, advice text, profile text, model text,
                  applied_skills text[], documentation_sources jsonb)
ai.optimize_query_with_context(p_query text, p_goal text, p_profile text,
                               p_function regprocedure)
    RETURNS TABLE(plan jsonb, advice text, profile text, model text,
                  applied_skills text[], documentation_sources jsonb,
                  knowledge_sources jsonb, requires_independent_verification boolean)
```
`review_function` performs a static LLM review of the definition (verdict `pass`/`needs_changes`/`ambiguous`, findings, logic) plus a separate field for independent verification evidence: the current `PASS` is displayed only when the definition, contract, and evidence match. `optimize_query*` return recommendations for preliminary EXPLAIN (estimated plan, without executing the query); the variant with an explicit signature connects the domain Skill and the mandatory independent verification flag.

### 6.5 LLM and Dialogues

```sql
ai.llm(p_system text, p_user text, p_profile text DEFAULT NULL,
       p_history jsonb DEFAULT '[]', p_skills text[] DEFAULT '{}')
    RETURNS TABLE(answer text, model text, profile text, finish_reason text,
                  prompt_tokens integer, completion_tokens integer, total_tokens integer,
                  latency_ms integer, applied_skills text[])
ai.llm_with_context(... те же аргументы ...)
    RETURNS TABLE(..., knowledge_sources jsonb)
ai.chat(p_conversation_id uuid, p_user text, p_system text DEFAULT NULL,
        p_profile text DEFAULT NULL, p_skills text[] DEFAULT '{}')
    RETURNS TABLE(answer text, model text, profile text, finish_reason text,
                  prompt_tokens integer, completion_tokens integer, total_tokens integer,
                  latency_ms integer, applied_skills text[], turn_number bigint)
ai.create_conversation(p_title text DEFAULT NULL) RETURNS uuid
ai.list_conversations()
    RETURNS TABLE(id uuid, title text, created_at timestamptz, updated_at timestamptz,
                  turn_count bigint)
ai.rename_conversation(p_conversation_id uuid, p_title text) RETURNS void
ai.delete_conversation(p_conversation_id uuid) RETURNS void
ai.compact_conversation(p_conversation_id uuid, p_keep integer DEFAULT 6) RETURNS jsonb
public.llm(p_system text, p_user text, p_profile text DEFAULT NULL,
           p_history jsonb DEFAULT '[]', p_skills text[] DEFAULT '{}')  -- passed through to ai.llm
```
`p_skills` accepts references of the form `name@version`. Without an explicit list, the dialogue may select Skills based on available schemas and found materials. `ai.llm_with_context` returns `knowledge_sources`, and `ai.chat` saves references in `ai.message.knowledge_sources`. `compact_conversation` compresses early turns into a brief summary, retaining the last `p_keep` turns (minimum 1); it returns `compacted_through`, `kept_turns`, `changed`. When compressing the dialogue and extracting a Skill draft, responses based on user materials are skipped.

### 6.6 Skills

```sql
ai.draft_skill(p_conversation_id uuid, p_name text, p_schema text DEFAULT NULL,
               p_profile text DEFAULT NULL) RETURNS jsonb
ai.publish_skill(p_draft jsonb, p_version integer DEFAULT 1) RETURNS text   -- 'name@version'
```
`draft_skill` assembles a draft from the dialogue and catalog: it returns `proposed_facts`, identified conflicts, and missing decisions. All proposed facts require explicit human confirmation. `publish_skill` publishes the full JSON version; multiple confirmed values for a single decision within a scope are rejected. Binding is a record in `ai.skill_binding` (trusted operation). Text variants: `ai.draft_skill_text`, `ai.publish_skill_text` (the draft is stored in `ai.interactive_skill_draft`).

### 6.7 Knowledge Layer

```sql
ai.add_artifact(p_name text, p_content bytea, p_format text DEFAULT NULL,
    p_metadata jsonb DEFAULT '{}', p_artifact_id uuid DEFAULT NULL,
    p_expected_version integer DEFAULT NULL) RETURNS jsonb
ai.set_artifact_access(p_id uuid, p_reader regrole DEFAULT NULL,
                       p_model_access boolean DEFAULT false) RETURNS void
ai.read_artifact(p_id uuid, p_version integer DEFAULT NULL)
    RETURNS TABLE(version integer, name text, format text, sha256 text,
                  metadata jsonb, content bytea)
ai.bind_artifact(p_id uuid, p_schema text, p_object text DEFAULT '') RETURNS void
ai.index_artifact(p_id uuid, p_version integer DEFAULT NULL) RETURNS jsonb
ai.process_artifact(p_id uuid, p_version integer DEFAULT NULL,
    p_skill_name text DEFAULT NULL, p_base_version integer DEFAULT NULL,
    p_vision_profile text DEFAULT NULL) RETURNS jsonb
ai.reprocess_artifact(p_id uuid, p_version integer DEFAULT NULL,
                      p_vision_profile text DEFAULT NULL) RETURNS jsonb
ai.artifact_status(p_id uuid) RETURNS jsonb
ai.import_artifact(p_batch text, p_path text, p_content bytea, p_schema text DEFAULT NULL,
    p_object text DEFAULT '', p_allow_model boolean DEFAULT false,
    p_process boolean DEFAULT true) RETURNS jsonb
ai.search_knowledge(p_query text, p_collection text DEFAULT 'all',
    p_schema text DEFAULT NULL, p_limit integer DEFAULT 12)
    RETURNS TABLE(collection text, source text, artifact_id uuid, version integer,
                  locator jsonb, excerpt text, score real)
ai.draft_skill_from_artifacts(p_name text, p_ids uuid[],
    p_base_version integer DEFAULT NULL, p_profile text DEFAULT NULL) RETURNS jsonb
ai.accept_knowledge_proposals(p_proposal uuid, p_ids integer[],
                              p_disclose boolean DEFAULT false) RETURNS jsonb
```
`p_collection` selects `user` (materials), `system` (technical corpus: PostgreSQL documentation, schema objects, Skills), or `all`. `add_artifact` without `p_artifact_id` creates a document and returns `artifact_id`, `version`, `sha256`, `format`. For a new version, specify the ID and the expected latest version number; re-uploading identical content returns `reused = true`. `process_artifact` indexes the document and, if `p_skill_name` is present, separately requests knowledge suggestions; in case of a model error, the indexing result is preserved. `import_artifact` detects re-uploads by owner, package, path, and content. `accept_knowledge_proposals` returns data for publishing suggestions to a Skill; the call is available to the owner of all source materials and requires `p_disclose => true`. Formats and limits:

| Format | Result | Limit |
| --- | --- | --- |
| TXT, Markdown (UTF-8; extensions `.md`, `.txt`) | full-text index | 2 MiB, 30,000 lines |
| JSON, XML, SQL | text search (JSON/XML are validated, XML with DTD/ENTITY is rejected) | 2 MiB, 30,000 lines |
| PNG, JPEG (`.jpg`) | `observations` via vision profile; hypotheses — separately in `interpretations` | 1 MiB, 8 MP (source ≤ 16 MiB) |
| PDF, DOCX and others | bytes are stored (`stored`), extractor unavailable | 16 MiB |

Text wrappers for materials include `add_artifact_text`, `process_artifact_text`, `reprocess_artifact_text`, `artifact_status_text`, `import_artifact_text`, and `bind_artifact_text`. For knowledge suggestions, use `draft_skill_from_artifacts_text`, `publish_knowledge_skill_text`, and `confirm_knowledge_skill_text`. `search_knowledge` and `read_artifact` return strings.

### 6.8 Structured Query and Transport

Extracting structured data from documents uses a common engine (`ai._llm_query_execute` / `_sq_validate` / `_sq_prompt`); the three interfaces differ only in how the result is returned. The model interprets the instruction taking Skills/Knowledge into account and returns JSON `{"columns":[{"name","type"}],"rows":[{...}]}`; PostgreSQL validates the structure, uniqueness and validity of column names, types, row consistency, ownership of `document_id` to the requested documents, limits (≤32 columns, ≤1000 rows, ≤1 MiB), and response truncation (`finish_reason ≠ stop`). SQL is constructed by the extension using `quote_ident` and data parameterization — the model does not generate executable SQL. Allowed types: `text`, `integer`, `bigint`, `numeric`, `boolean`, `date`, `timestamp`, `timestamptz`, `jsonb`. Document content is treated as data, not instructions; missing information is `NULL`, not fabricated values. Successful JSON and type validation does not prove the factual accuracy or completeness of the extracted data.

```sql
ai.llm_query_cursor(p_instruction text, p_document_ids bigint[], p_profile text,
                    p_skill text DEFAULT NULL) RETURNS refcursor
ai.llm_query(p_instruction text, p_document_ids bigint[], p_profile text,
             p_schema jsonb, p_skill text DEFAULT NULL) RETURNS SETOF record
```

`llm_query_cursor` — a dynamic schema determined by the instruction and the model. Validation and typing of all rows complete before the cursor is opened; there are no repeated LLM calls during `FETCH`. The cursor lives within a single transaction: use explicit `BEGIN`/`COMMIT`; with autocommit and connection pools, the cursor closes along with the transaction. `llm_query` — a typed result: the required schema (`schema jsonb`) is passed to the model **before generation**, the caller specifies a consistent column definition list (`AS t(...)`); an incompatible schema is rejected. Both functions `VOLATILE` / `PARALLEL UNSAFE` (access to an external API). The profile must be attached to a FOREIGN SERVER (`server_name`); documents are read with RLS applied.

```sql
-- Dynamic cursor (the instruction determines the schema)
BEGIN;
SELECT ai.llm_query_cursor(
  p_instruction  => 'Extract the line items, quantities, and units of measure.',
  p_document_ids => ARRAY[101,102]::bigint[], p_profile => 'unified_demo') AS cursor_name \gset
FETCH ALL FROM :"cursor_name";
COMMIT;

-- Typed result (the caller supplies the schema and PostgreSQL computes the aggregate)
SELECT material, unit, SUM(quantity) AS total_quantity
FROM ai.llm_query(
  p_instruction  => 'Extract the line items.',
  p_document_ids => ARRAY[101,102]::bigint[], p_profile => 'unified_demo',
  p_schema       => '[{"name":"material","type":"text"},{"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]'::jsonb)
  AS t(material text, quantity numeric, unit text)
GROUP BY material, unit;
```

Semantic foreign tables use the same engine (`resource 'structured_query'`): the document source is fixed (`source`), the schema is taken from the table definition, and interpretation rules are defined by the Skill. Extraction is one-time; with `ReScanForeignScan` and unchanged parameters, rows are reused (without re-invoking the model). Projection/filter pushdown, persistent caching, and parallel scanning are not implemented. A full FDW Handler requires a built `ai_fdw.so`.

```sql
CREATE FOREIGN TABLE ai.invoice_items (document_id bigint, material text, quantity numeric, unit text)
  SERVER llm_unified_demo
  OPTIONS (resource 'structured_query', source 'demo_invoices', profile 'unified_demo', skill 'invoice-items@1');
SELECT material, unit, SUM(quantity) FROM ai.invoice_items GROUP BY material, unit;

-- Foreign table for /models (structured provider data, no model generation)
CREATE FOREIGN TABLE ai.available_models (id text, object text, created bigint, owned_by text)
  SERVER llm_unified_demo OPTIONS (resource 'models');
SELECT id FROM ai.available_models WHERE id LIKE 'qwen%';
```

Transport functions `ai_fdw` (all HTTP calls are centralized here):

```sql
ai_fdw.complete(p_server name, p_request jsonb) RETURNS jsonb
ai_fdw.models(p_server name) RETURNS jsonb
ai_fdw.embeddings(p_server name, p_request jsonb) RETURNS jsonb
ai_fdw.diagnostics(p_server name) RETURNS jsonb
ai.attach_profile_server(p_profile text, p_server name DEFAULT NULL) RETURNS name
```

`diagnostics` checks connection and authorization (returns `ok`, `latency_ms`, `model_count`); `models` returns the provider's model list. The API address is taken only from server parameters — it cannot be overridden by request parameters. The effective role is determined by GUC `role` / `session_user` (correct after `SET ROLE`/`RESET ROLE`), `USAGE ON FOREIGN SERVER` is checked, and the USER MAPPING for this role is selected; if personal authorization fails, there is no fallback to PUBLIC credentials. Keys are stored in `ai_fdw.secret` by reference and do not appear in logs or diagnostics. Direct calls to `pgsql-http` functions by unprivileged roles are prohibited. `attach_profile_server` — an administrative idempotent operation: creates a server, moves the key to the transport, and creates a USER MAPPING (called automatically during profile registration and update). For details, see the [security model](security_model.md).

## 7. Step-by-Step Scenarios

The examples are designed for the demo database from the quick start. SQL calls are executed in psql or DBeaver; PowerShell commands are run from the root of the source repository.

### 7.1 Profile Configuration (Administrator, One-Time)

```sql
-- Local OpenAI-compatible API:
SELECT ai.register_model_profile('http://MODEL_HOST:8000/v1', 'warehouse_chat', 'MODEL_ID');

-- Direct HTTPS:
SELECT ai.register_model_profile('https://api.provider.example/v1', 'warehouse_cloud', 'MODEL_ID');
```

Expected result: the function returns the profile name. The three-argument call does not access the network; the address must end with `/v1`.

For a secure profile, load the key separately. Example for the **Bind parameter(s)** window in DBeaver:

```sql
SELECT ai.set_model_api_key('warehouse_cloud', CAST(:api_key AS text),
       ARRAY['knowledge_author'::regrole]);
```

Parameter logging settings, the psql variant with `\bind`, and the rotation order are described in the [API key guide](security_model.md#secrets-ir01). If the profile must use custom materials, the administrator enables `knowledge_text` for this profile. The owner separately permits the transfer of the required materials to the model.

Select the profile in the author's session. For the demo database installed from release files, substitute `knowledge_demo` in both `SET` commands below. It is created by the script [configure_demo_model.sql](../examples/release/configure_demo_model.sql). The `knowledge_demo_flash_next` profile is configured separately on the live stand `knowledge_layer`. The example below uses `warehouse_cloud`, created in this section.

```sql
SET ai.model_profile = 'warehouse_cloud';
SET ai.reviewer_profile = 'warehouse_cloud';
SET ai.knowledge_rag = on;

SELECT answer, model, finish_reason FROM ai.llm(NULL, 'Reply with one word: ready.');
SELECT ai.create_conversation('Учёт материалов') AS conversation_id;
```

In DBeaver, pass the returned UUID from the dialog to `:conversation_id` via the parameters window:

```sql
SELECT ai.chat_text(CAST(:conversation_id AS uuid), 'How are materials tracked in the database?');
```

In psql, the ID can be saved without manual copying:

```sql
SELECT ai.create_conversation('Учёт материалов') AS conversation_id \gset
SELECT ai.chat_text(:'conversation_id'::uuid, 'How are materials tracked in the database?');
```

Expected result: a text response from the model. With User RAG enabled and permitted materials, the response relies on the found fragments; links to sources are preserved in the dialog history.

### 7.2 Creating a Function

**Direct creation** — for objects without a formal policy:

```sql
SELECT signature, ddl, assumptions, applied_skills
FROM ai.make_func('draft_author.count_warehouses_demo',
    'Create a function with no arguments. Return the number of rows in material.warehouse as bigint.');
```

Expected result: one row with the signature, ready DDL, and assumptions; the function is already created in the database.

**Managed path** (recommended for goals with a formal Skill): `prepare → независимая проверка → apply_draft`.

For a new goal, omit `p_replace`. If `draft_author.warehouse_receipts` already exists, pass `p_replace => true`. Take the number `draft_id` from the generator's response.

```sql
SELECT draft_id, ddl, assumptions, review FROM ai.prepare_func(
    'draft_author.warehouse_receipts',
    'Calculate official receipts in kilograms for one warehouse over a period. Pass the warehouse and both dates as arguments.');
```

What to look for in the response:

- `draft_id` is not `NULL` — the draft is ready, proceed to verification.
- `draft_id` equals `NULL` — generation stopped (`needs_clarification` or `conflict`). Read the clarification in `assumptions` or use `ai.prepare_func_text`: it prints the reasons and missing decisions. A request "including drafts" contradicts the `posted` filter in the demo Skill — this is an expected conflict, not a failure.
- `review` — the LLM review verdict (`pass`/`needs_changes`/`ambiguous`) and findings. This is not an independent check.

In the source repository, the trusted executor checks exactly the draft. Substitute the container name, database, and actual numeric ID:

```powershell
$draftId = Read-Host 'ID черновика'
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer --draft $draftId
```

Expected result: JSON with the verdict and the result of each property; with `PASS`, the evidence is recorded in `ai.skill_verification`. Verdicts: `PASS` (all checks passed), `FAIL` (expected/actual value), `INCONCLUSIVE` (e.g., catalog discrepancy with the snapshot — update `init_catalog` and retry), `UNSUPPORTED` (admission denied), `ERROR` (preparation/execution failure).

In DBeaver, substitute the ID in both calls. In psql, use the numeric value of this same draft. Applying a managed object requires a current `PASS`.

```sql
SELECT ai.check_draft_text(CAST(:draft_id AS bigint));
SELECT * FROM ai.apply_draft(CAST(:draft_id AS bigint));
SELECT * FROM ai.explain_generation('draft_author.warehouse_receipts(integer,date,date)');
```

`check_draft_text` prints the evidence status: `not configured` (no binding), `stale draft or Skill` (DDL or binding changed), `awaiting trusted evidence` (check not started), `invalid PASS evidence` (evidence does not cover all checks), or the verdict itself. `apply_draft` without a valid `PASS` will return status `verification_required`. After successful application, `explain_generation` will show the last generation with provenance.

### 7.3 Creating a View

```sql
SELECT draft_id, ddl, assumptions, review FROM ai.prepare_view(
    'draft_author.completed_by_type', 'Show the number of completed services by service type.');
```

Check the returned `draft_id` via `unified_verify.py --draft`, then call `ai.apply_draft` with the same ID. The view has no call parameters. To check an already published view, use `--view схема.имя`.

For a simple goal without a formal Skill, you can create the view immediately:

```sql
SELECT view_name, ddl FROM ai.make_view('draft_author.draft_operations_demo',
    'Show id, warehouse_id, and operation_date from material.operation for rows with status draft.');
```

### 7.4 Adding External Documents

**Uploading a file in psql** via large object:

```sql
\set ON_ERROR_STOP on
BEGIN;
\lo_import 'examples/knowledge_layer/materials/warehouse-method.md'
\set artifact_oid :LASTOID
SELECT ai.add_artifact('warehouse-method.md', lo_get(:artifact_oid))::text AS receipt \gset
SELECT lo_unlink(:artifact_oid);
COMMIT;
SELECT (:'receipt'::jsonb->>'artifact_id') AS artifact_id \gset
```

Expected result: the variable `artifact_id` contains the UUID of the new document. The receipt includes `artifact_id`, `version`, `sha256`, and `format`.

**Uploading and indexing text from SQL in DBeaver:**

```sql
SELECT ai.import_artifact_text('guide', 'warehouse-notes.md',
    convert_to('Поступления материала учитываются в килограммах.', 'UTF8'),
    'material', 'operation');
SELECT source, excerpt FROM ai.search_knowledge('поступления материала', 'user', 'material', 5);
```

Expected result: the wrapper prints the path, UUID, version, and processing status; search returns fragments with relevance scores. Re-uploading the same content by the same owner in the same package is recognized as a duplicate (`already uploaded`).

If the document was uploaded via `add_artifact`, bind it and build the index separately. The example continues the upload via `\lo_import` in psql:

```sql
SELECT ai.bind_artifact(:'artifact_id', 'material', 'operation');
SELECT ai.index_artifact(:'artifact_id');
SELECT source, excerpt FROM ai.search_knowledge('Как считаются поступления материала?',
    'user', 'material', 5);
SELECT * FROM ai.search_knowledge('material.operation', 'system', 'material');
SELECT ai.artifact_status(:'artifact_id');
```

Expected result: `index_artifact` returns `run_id`, `status = 'ready'`, and the number of fragments; `artifact_status` shows the version, processing status, model access, and bindings. The `system` collection searches the technical corpus (PostgreSQL documentation, schema objects), not your materials.

**Images.** Use the UUID of the uploaded PNG or JPEG and a profile with `knowledge_vision`. Calling `set_artifact_access` sets both access parameters. `NULL` will disable access for the previous reader role, if such a role was set.

```sql
SET ai.knowledge_vision_profile = 'vision_profile';
SELECT ai.set_artifact_access(:'artifact_id', NULL, true);
SELECT ai.process_artifact(:'artifact_id');
```

Expected result: status `ready`, the result contains `observations` (model observations) and separately `interpretations` (hypotheses). Without permitted model access, the status will remain `requires_vision`.

**Batch loading a directory** from the source repository in PowerShell 7:

```powershell
./examples/knowledge_layer/load_directory.ps1 `
  -Directory examples/knowledge_layer/materials -Batch sample-materials `
  -Container unified-skills-pg -Schema material
```

**New version of the same document** via psql. Save `artifact_id` from the first upload and check the current value of `latest_version` via `ai.artifact_status`. The example expects version 1.

```sql
SELECT ai.add_artifact('warehouse-method.md',
    convert_to('Официальные поступления материала учитываются в килограммах.', 'UTF8'),
    p_artifact_id => :'artifact_id'::uuid, p_expected_version => 1);
SELECT ai.process_artifact(:'artifact_id'::uuid);
```

Expected result: a receipt with `version = 2`. If the latest version has changed, the call is rejected with a request to reload the document — this is protection against version races.

### 7.5 Creating and Using a Skill

**S1. Simple Skill from a Dialogue.** Example for psql. Verify the Skill project and reconcile facts before publication.

```sql
SELECT ai.create_conversation('Учёт поступлений') AS conversation_id \gset
SELECT answer FROM ai.chat(:'conversation_id'::uuid,
  'An official warehouse receipt has operation_type=receipt and status=posted. The unit for quantity is kilograms.');
SELECT ai.draft_skill(:'conversation_id'::uuid, 'warehouse-notes', 'material') AS skill_draft \gset
SELECT jsonb_pretty(:'skill_draft'::jsonb);
```

Expected result: JSON containing descriptions, instructions, catalog objects, and proposed facts (`proposed_facts`), conflicts, and missing decisions. The draft is extracted only from turns without user materials.

```sql
SELECT ai.publish_skill(:'skill_draft'::jsonb);
```

Expected result: string `warehouse-notes@1`. Proposed facts remain drafts until explicitly confirmed.

**S2. Formal Version of Unified Skill.** Full work declarations are located in the [demo SQL](../examples/unified_skills/skills.sql). Below is a fragment of the structure. Publication requires all mandatory decisions and a valid SHA-256 package hash. `anchors` and `clauses` are optional.

```jsonc
{
  "name": "material-receipts",
  "description": "...",
  "instructions": "...",
  "catalog_objects": ["material.operation"],
  "sql_examples": [],
  "requires_snapshot": true,
  "unified": {
    "domain": "material",
    "scope": "warehouse_receipts",
    "object_kind": "function",
    "required": ["source", "entity", "measure", "aggregate", "status", "unit",
                 "join", "date", "bounds", "empty", "null",
                 "argument_types", "return_type", "operation"],
    "anchors": ["посчитай официальные поступления по складу за период"],
    "clauses": { "включая черновики": { "status": "all" } },
    "facts": [
      { "id": "warehouse_receipts.measure", "decision": "measure", "value": "quantity",
        "scope": { "domain": "material", "scope": "warehouse_receipts" },
        "version": 1, "status": "confirmed", "source": "synthetic_lab/schema/01_material.sql" }
    ],
    "attributes": { "null_input": "STRICT", "volatility": "STABLE", "security": "INVOKER" }
  },
  "verification": { "package": "material-receipts", "sha256": "<64 hex>" }
}
```

- `facts[].status`: `confirmed` — confirmed knowledge (maximum one per decision in the domain; otherwise publication is rejected), `proposed` — draft proposal.
- `verification.package` references a trusted verification package (example — `examples/unified_skills/checks/material-receipts.json`: `decisions`, `fixtures[]` with SHA-256, `shape`, `arguments`, `result`). The package must include properties P4b and P6; its scope changes only with a new Skill version.

Binding to a new target (trusted operation). In the demo database, the binding of `material-receipts@1` to `draft_author.warehouse_receipts` has already been created by the installer.

```sql
INSERT INTO ai.skill_binding (target_schema, target_function, skill_name, skill_version)
VALUES ('draft_author', 'warehouse_receipts', 'material-receipts', 1);
```

To change the formal contract, publish a new version with agreed `unified.facts` and the corresponding verification package. Then switch the binding. The old version remains in the registry.

**S3. Knowledge from Materials (Knowledge Layer):**

```sql
SELECT ai.draft_skill_from_artifacts('material-receipts', ARRAY[:'artifact_id'::uuid], 1) AS proposal \gset
SELECT jsonb_pretty(:'proposal'::jsonb);
SELECT :'proposal'::jsonb->>'proposal_id' AS proposal_id \gset
```

Expected result: JSON containing `proposal_id`, `base_version`, numbered `suggestions` and `missing_knowledge`. Save `proposal_id` from the response and verify the proposals. The next call publishes proposal ID 1 as draft knowledge and requires explicit owner consent for disclosure. Changing a confirmed rule undergoes separate approval and verification.

```sql
SELECT ai.publish_skill(
    ai.accept_knowledge_proposals(:'proposal_id'::uuid, ARRAY[1], true),
    2);
```

Expected result: string `material-receipts@2`. The call is rejected if the base Skill version has changed, if you are not the owner of all source materials, or if `p_disclose` is not `true`.

**S4/S5. Verification of an Existing Object** (LLM not required):

```powershell
python scripts/unified_verify.py --container my-pg --function 'draft_author.warehouse_receipts(integer,date,date)'
python scripts/unified_verify.py --container my-pg --view 'draft_author.completed_by_type'
```

**Usage in Dialogue and Generation.** In `chat` and `llm`, you can pass `p_skills => ARRAY['material-receipts@1']`. `prepare_*` uses the target binding from `ai.skill_binding`. `draft_skill_from_artifacts` receives the Skill name and, when augmenting an existing Skill, an explicit `p_base_version`.

### 7.6 Optimization and Republishing

```sql
BEGIN READ ONLY;
SELECT plan, advice, documentation_sources, requires_independent_verification
FROM ai.optimize_query_with_context(
    'SELECT draft_author.warehouse_receipts(1, DATE ''2026-03-01'', DATE ''2026-04-01'')',
    'Assess the plan and propose a change that preserves the measure, filters, and boundaries.',
    NULL, 'draft_author.warehouse_receipts(integer,date,date)');
COMMIT;

-- Apply the optimization through a new draft.
SELECT draft_id, ddl FROM ai.prepare_func('draft_author.warehouse_receipts',
    'Preserve the total of official receipts for the warehouse and the interval [start, end). Move the filtering into the eligible CTE.',
    true);
-- Then verify draft_id independently and run apply_draft.
```

The optimizer changes nothing in the database: it returns an estimated plan and recommendations. The `requires_independent_verification = true` flag indicates that applying the change is possible only via the managed path described in 7.2.

### 7.7 Extracting Data from Documents (Structured Query)

This route differs from SQL generation: the source data consists of unstructured documents, not database tables. The model extracts values, while PostgreSQL handles typing and computation. The demonstration invoice set is `demo/demo_documents.sql` (a synthetic testbed, not DVD Rental); documents 101–106 include various formats, missing information, different units of measurement, and an injection string in document 106.

**Step 1. Load documents and attach a profile.** Documents are loaded idempotently (`ON CONFLICT DO NOTHING`). The profile must be attached to the FOREIGN SERVER transport; for the real model, `unified_demo` is used (server `llm_unified_demo`), while for deterministic checks, the mock profile `legacy_demo` is used.

```sql
\i demo/demo_documents.sql
SELECT profile, model, server_name FROM ai.model_profile WHERE profile = 'unified_demo';
SELECT ai_fdw.diagnostics('llm_unified_demo')::text;   -- ok, latency_ms, model_count
```

**Step 2. Dynamic cursor — schema is determined by the prompt.** Two different prompts for the same documents yield different schemas. The cursor requires an explicit transaction; with `FETCH`, the model is not called again.

```sql
BEGIN;
SELECT ai.llm_query_cursor(
  p_instruction => 'Extract the line items, quantities, and units of measure.',
  p_document_ids => ARRAY[101,102]::bigint[], p_profile => 'unified_demo') AS cur \gset
FETCH ALL FROM :"cur";
COMMIT;
```

Expected result: 4 items (101: Sheet Steel 120 kg, Copper 35 kg; 102: Aluminum 80 kg, Sheet Steel 50 kg). The prompt "Extract invoice numbers and delivery dates" for the same documents will return a different schema — numbers and dates.

**Step 3. Typed result for JOIN and aggregation.** The schema is passed to the model before generation; PostgreSQL performs the computations.

```sql
SELECT material, unit, SUM(quantity) AS total_quantity
FROM ai.llm_query(
  p_instruction => 'Extract the line items.', p_document_ids => ARRAY[101,102]::bigint[],
  p_profile => 'unified_demo',
  p_schema => '[{"name":"material","type":"text"},{"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]'::jsonb)
  AS t(material text, quantity numeric, unit text)
GROUP BY material, unit ORDER BY material, unit;
```

Expected result: Aluminum 80, Copper 35, Sheet Steel 170. The missing unit of measurement (document 106) arrives as `NULL`; the injection string in document 106 is treated as data and does not create a `hacked` column.

**Step 4. Foreign tables and logging.** Semantic FTs (`ai.invoice_items`, `ai.invoices`) extract data across the entire source `demo_invoices` according to Skills rules `invoice-items@1` / `invoice-header@1`. Ready-made scenarios: `demo/structured_query_demo.sql`, `demo/foreign_tables_demo.sql`, and the consolidated `demo/three_interfaces_demo.sql` (three interfaces to the same documents). E2E with the real model — `scripts/real_model_e2e.sql`.

```sql
SELECT status, row_count, validation_status, model, finish_reason
FROM ai.llm_query_run ORDER BY created_at DESC LIMIT 5;
```

Expected result: records `completed` / `validation ok` with the actual model and `finish_reason = stop`; the log contains only fingerprints (SHA-256), without keys or document content. The number of model calls is controlled via `ai.llm_usage`.

## 8. Diagnostics

### 8.1 Common Observations

| Observation | What to Check |
| --- | --- |
| `401` from API | key, its expiration date, and binding to the profile. Verify the authorized request via `ai.llm` or `ai.chat` |
| `404` from API | final route `/v1/chat/completions` and the presence of a configured model ID at the provider |
| `Access denied to authenticated model profile` | the role must have the necessary privileges on the SQL API and be allowed for the specific profile |
| `Authenticated model request failed` | network availability from the PostgreSQL server and trust in the HTTPS certificate |
| `finish_reason: length` | generation limit in the profile and request format. For models with thinking, account for reasoning tokens if the provider includes them in the limit |
| `verification_required` | perform an independent check for the current draft ID and verify the result via `ai.check_draft_text` |
| Transport connection failed (08006) | the model endpoint is unavailable **from the PostgreSQL server** (network/address). Check `ai_fdw.diagnostics('<сервер>')`; this is a network restriction, not a code defect. There is no hidden fallback to the previous route |
| No USAGE / allowed mapping | the role must have `USAGE ON FOREIGN SERVER` and USER MAPPING (or an explicit `allow_public_mapping=true` server). Check the effective role after `SET ROLE` |
| Result schema mismatch | for `ai.llm_query`, the model returned a schema different from the required one (`schema jsonb`), or the column definition list is incompatible. Align `schema` and `AS t(...)` |
| Truncated model response | `finish_reason ≠ stop` — the response was rejected as incomplete; increase the profile's `max_tokens` |
| Row references unknown document_id | the model returned `document_id` outside the requested set — the engine rejects the row (source membership check) |

### 8.2 Error Messages

| Message | Cause and Action |
| --- | --- |
| `Unknown model profile: <имя>` | profile is not registered or the name in `SET`/`p_profile` differs. Check `SELECT profile FROM ai.model_profile` |
| `Provide an HTTP(S) base URL ending in /v1` | registration address must end with `/v1`, without query and fragment |
| `Model discovery requires exactly one model...` | two-argument registration is possible only with a single model on the server. Use three-argument registration with an explicit ID |
| `API keys require a canonical HTTPS chat-completions endpoint` | key is valid only for the canonical HTTPS endpoint without redirects |
| `No permitted Knowledge Layer model profile` | `knowledge_text` is not enabled for the profile (or `knowledge_vision` for images). Enabled by the administrator |
| `Artifact not available` | document does not exist or belongs to another role. Operate as the owner |
| `Artifact version changed; reload before adding a new version` | `p_expected_version` does not match the latest version. Re-read the status and retry with the current number |
| `Text indexing limit is 2 MiB` / `... 30000 lines` | text material exceeds the limit. Split the document into parts |
| `Image exceeds 1 MiB or 8 megapixels` | reduce image size or resolution |
| `XML declarations for entities or DTD are unsupported` | remove DOCTYPE/ENTITY from XML |
| `Base Skill changed; generate a new proposal` | Skill version changed after proposal creation. Generate the proposal again |
| `The source owner must explicitly approve disclosure...` | `p_disclose => true` and ownership of all source materials are required |
| `Multiple formal Skills govern <цель>` | more than one formal Skill is bound to the target. Keep only one binding |
| `No catalog snapshot for schema <имя>` | execute `ai.init_catalog('<схема>')` |
| `Conversation has no user messages` | `draft_skill` requires at least one user turn without user materials |

## 9. Developer Scripts

| Script | Purpose |
| --- | --- |
| `scripts/build_extension.py` | build control and versioned SQL for package `CREATE EXTENSION postgresql_openai` |
| `scripts/build_ai_fdw.py` | Build the control and versioned SQL files for `ai_fdw`. Use PGXS to build the required `ai_fdw.so` separately. |
| `scripts/test_ai_fdw_transport.py` | deterministic checks for transport and authorization T01–T12 on a mock stand |
| `scripts/acceptance_structured_query.sql` | reproducible checks for Q/J/F/R (Structured Query, log, external tables, typed interface) on a mock stand; run `psql -f` |
| `scripts/real_model_e2e.sql` | small e2e with a real model (profile `unified_demo`): extraction, dynamic/required schema, NULL, injection-as-data, semantic FT, rescan; run `psql -f` when endpoint is available |
| `scripts/unified_verify.py` | trusted executor: independent verification of draft (`--draft`), functions (`--function <сигнатура>`), views (`--view`); parameters `--container` (required), `--database` (default `postgres`), `--user`, `--packages` (default `examples/unified_skills/checks`); prints JSON with the result of each property |
| `scripts/import_postgres17_docs.py` | import sections of PostgreSQL 17 PDF documentation into `ai.postgres_doc_chunk`. This separate tool requires `pypdf` |
| `scripts/embed_postgres_docs.py` | backfill documentation vectors via OpenAI-compatible endpoint |
| `scripts/serve_doc_embeddings.py` | CPU endpoint for documentation embeddings for demos |
| `scripts/mock_llm_endpoint.py` | local stub for `/v1/models` and `/v1/chat/completions` via JSON rules for checks without an external model |
| `examples/knowledge_layer/load_directory.ps1` | batch loading of file catalog (`-Batch`, `-Schema`, `-Include`, `-NoProcess`, `-AllowModel`, `-VisionProfile`) |
| `benchmark/synthetic/run.py` | isolated verification stand (Docker, `--network none`), JSON proofs in stdout |

## 10. Repository Development Rules

Working rules for the source repository are described in AGENTS.md (`AGENTS.md` in the source repository). Extension build and trusted executor are located in the source repository. For installing a ready-made package, release files and PostgreSQL dependencies are sufficient. [Installation instructions](../README.md)

Contractual expectations are taken from approved inputs. For methodology changes, use the protocol amendment process (`benchmark/protocol_amendment_proposal.md` in the source repository). Skill publication and SQL draft application maintain the independence of the verification package from generation.
