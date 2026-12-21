# Developer guide · postgresql_openai 0.4.9

[Русская версия](ru/developer_guide.md)

Use a fresh database and the current main checkout for these examples. The original v0.4.9 source tag predates the warehouse demo fixes.

See the [installation instructions](../README.md), [Unified Skills examples](../examples/unified_skills/skills.sql), and the [warehouse case study](developer_guide_case_study.md).

See also [Structured Query](structured_query.md), the [security model](security_model.md), and the [migration guide](migration_guide.md).

[Warehouse walkthrough](developer_guide_case_study.md) · [Monthly report (Russian)](ru/grs_monthly_report.md)

## 1. What the extension does

PostgreSQL calls an OpenAI-compatible service for SQL generation, review and document extraction. PostgreSQL applies the resulting SQL and checks types. Developers verify domain results. See [compatibility](compatibility.md).

Capabilities:

- **Unified transport `ai_fdw`** — all calls to model APIs (complete / models / embeddings / diagnostics) use the libcurl transport in `ai_fdw`. The package retains `pgsql-http` as a compatibility dependency. The connection is defined by a FOREIGN SERVER, credentials are provided by a USER MAPPING for the effective role with a reference to a secure secret storage. `postgresql_openai` depends on `ai_fdw` and contains no direct HTTP calls. See [ai_fdw architecture](security_model.md).
- **LLM client** (`ai.llm`, `ai.chat`) — response generation via the unified transport.
- **Catalog and snapshots** — the model sees only the allowed schema context (`ai.catalog_snapshot`).
- **SQL generation** — create unmanaged objects directly or prepare a draft for review.
- **Structured Query** — table extraction from documents: `ai.llm_query_cursor` (dynamic schema), `ai.llm_query` (typed `SETOF record` for SELECT/JOIN), and semantic foreign tables. A common engine validates and types rows on the PostgreSQL side; the log is `ai.llm_query_run`. See [Structured Query Engine](structured_query.md).
- **Unified Skills** — immutable versions in `ai.skill` and assignments in `ai.skill_binding`.
- **Knowledge Layer** — external documents (artifacts), full-text search, and knowledge suggestions (`ai.artifact*`, `ai.knowledge_chunk`, `ai.knowledge_proposal`).
- **PostgreSQL RAG** — a corpus of official PostgreSQL documentation for generation and optimization (`ai.postgres_doc_chunk`, `ai.doc_embedding_profile`).

### 1.1 Two Generation Paths

The core idea of the extension is to separate free-form creativity from controlled changes.

| Path | When to Use | What Happens |
| --- | --- | --- |
| Direct (`make_*`) | Goals without a formal policy: demo objects, one-off tasks | The model generates SQL, and the object is created immediately |
| Draft | Required for formal Skills | Inspect SQL and review findings, apply in a transaction and test before committing |

The controlled path looks like this:

```text
prepare_func / prepare_view → check_draft_text → export_draft
BEGIN → apply_draft → compare against expected results → COMMIT / ROLLBACK
```

A proposal becomes a confirmed decision only after explicit selection. Review by a model cannot establish correctness on data.

### 1.2 Separation of Processing Routes

SQL generation and data extraction from documents are different routes. Do not mix them: if the source structured data is already in PostgreSQL, do not pass it to the model for computations that can be performed by SQL. The model is responsible for understanding and interpretation; PostgreSQL is responsible for typing, computation, access, and independent validation.

| User Request | Route |
| --- | --- |
| Calculate receipts from existing rows | Prepare SQL and compare the result with a reference query |
| Create a calculation function | `ai.prepare_func` / `ai.make_func` |
| Validate an existing function | `ai.review_function` |
| Get a domain explanation | `ai.chat` + Knowledge + Skills |
| Extract line items from text invoices (one-off, schema unknown) | `ai.llm_query_cursor` |
| Extract line items for subsequent JOIN / aggregation (schema known) | `ai.llm_query` |
| Regularly access external documents as a table | semantic FOREIGN TABLE |
| Get available models | FDW `/models` (`ai.available_models`) |

See sections 7.2–7.3 for draft generation and sections 6.8 and 7.7 for typed extraction.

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

**Step 1.** Follow the [installation instructions](../README.md) to install server files. The next SQL block illustrates what the installer in step 2 does in the demo database. Skip this block if using that installer.

```sql
CREATE EXTENSION ai_fdw CASCADE;        -- installs http (pgsql-http)
CREATE EXTENSION postgresql_openai;     -- requires ai_fdw
SELECT extname, extversion FROM pg_extension
WHERE extname IN ('ai_fdw', 'postgresql_openai') ORDER BY extname;
```

Expected versions — `ai_fdw 0.2.0`, `postgresql_openai 0.4.9`.

**Step 2. Deploy the demo database** (from the root of the release repository):

```sh
createdb knowledge_layer_demo
psql -d knowledge_layer_demo -f examples/release/install_demo.sql
psql -d knowledge_layer_demo -f examples/release/check_demo.sql
```

The installer creates the material and draft_author schemas, eight operations, a catalog snapshot and the material-receipts@1 binding. The offline check verifies the 22 kg total, profile settings and knowledge search.

**Step 3. Connect the model.** The API address must be accessible to the **PostgreSQL server**, not your client:

```sh
psql -d knowledge_layer_demo -v model_base_url="http://MODEL_HOST:8000/v1" -v model_id="MODEL_ID" -f examples/release/configure_demo_model.sql
```

The script registers profile `knowledge_demo` and enables `knowledge_text` for it (access to user materials). For an HTTPS provider with a key, see scenario 7.1. Set the password for role `knowledge_author` using the `\password knowledge_author` command in psql if you connect via password.

**Step 4. Check the environment as the demo administrator**, after configuring the profile.

```sql
SELECT * FROM ai.check_environment();
```

Expected result: five rows (`http_available`, `http_installed`, `model_profiles`, `catalog_snapshots`, `embedding_profile`) with `ok = true` for the first four. `embedding_profile` may be `false` — then hybrid documentation search works as regular full-text search.

The installer already grants SELECT on the usage ID for INSERT … RETURNING. Keep the rest of the journal private.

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
| Formal Skill | A Skill with a `unified` contract, mandatory decisions and confirmed facts |
| Binding | A record in `ai.skill_binding`: which Skill version is active for a schema or a specific object. Exact binding takes precedence over schema-level binding; one formal Skill per target |
| Fact | A domain decision in a Skill. `proposed` is a draft proposal, `confirmed` is confirmed knowledge (maximum one per decision in scope) |
| Draft | A record in `ai.generation_draft`: generated SQL with status `prepared`. Applied via `apply_draft`, rejected via `invalidated` |
| Contract | `ai.describe_contract` shows requirements and origin for a function or view, including manually created objects |
| Artifact (Material) | An external document in `ai.artifact` with versions (`ai.artifact_version`). The owner manages access for the reader and the model |
| User RAG | Search over user materials. Enabled by `ai.knowledge_rag = on`, the profile must have `knowledge_text`, the material owner must allow passing it to the model |
| System RAG | Search over the technical corpus: PostgreSQL documentation and schema objects. Selected separately from User RAG |
| Knowledge Proposal | A record in `ai.knowledge_proposal`: facts extracted from materials, awaiting confirmation by the owner |
| Text Wrappers | Functions `*_text`: format the result for psql and DBeaver, where tabular values are inconvenient to read |

## 4. Installation and Configuration

### 4.1 Delivery Options

Install pgsql-http, the matching `ai_fdw.so` and both pairs of control and SQL files. `CREATE EXTENSION ai_fdw CASCADE` creates the required http extension if absent. Then create postgresql_openai.

Use a new database. See [installation options](../README.md) and [the warehouse example](developer_guide_case_study.md).

For a demo database installed from release files, use profile `knowledge_demo` — it is created by [configure_demo_model.sql](../examples/release/configure_demo_model.sql).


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

Starting with 0.4.7, mapped profiles use `ai.set_reasoning(profile, mode)` for a
transaction override and `ai.set_model_profile_reasoning(profile, mode)` for the
saved default. Both take the name from `ai.model_profile.profile`.
The settings above continue to apply to unmapped profiles.
[Configuration and examples for Qwen and Hy4](reasoning.md)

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
| `ai.skill` | `name`, `version`, `description`, `instructions`, `catalog_objects`, `sql_examples`, `requires_snapshot`, `extensions`, `unified`, `proposed_facts`, `confirmed_knowledge` |
| `ai.skill_binding` | Which version is active for an object: `target_schema`, `target_function` (empty — entire schema), `skill_name`, `skill_version`. Exact binding takes precedence over schema-level; one formal Skill per target |
| `ai.interactive_skill_draft` | Drafts of text wrapper Skills: `owner_oid`, `draft` (jsonb) |

### 5.4 SQL Object Generation

| Object | Content |
| --- | --- |
| `ai.function_generation` | Generation history: target, `signature`, `ddl`, `assumptions`, generator provenance (`generator_profile`, `generator_model`, `generator_prompt_sha256`, `catalog_sha256`), `applied_skills[]`, `review` |
| `ai.generation_draft` | SQL, review, schema and Skill fingerprints, status and generation ID. Application checks integrity and current requirements. |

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

- `knowledge_author` creates drafts and manages conversations and documents.
- `knowledge_reader` — reading available materials and statuses in the demo. Reprocessing remains with the author.
- Administrator (`postgres`) — profiles, keys, snapshots, installation.

### 5.8 Structured Query and Transport

| Object | Content | Populated by |
| --- | --- | --- |
| `ai.structured_document` | document for extraction: `id`, `source`, `title`, `content`, `owner_oid`, `reader_oid`, `sha256`; RLS (read by owner or member of role `reader_oid`) | document owner; demo — [invoice fixtures](../examples/structured_query/demo_documents.sql) |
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
Checks: `http_available`, `http_installed`, `model_profiles`, `catalog_snapshots`, `embedding_profile`. With `p_network => true`, the function probes `/models` through the server configured for each profile, including the embeddings profile. The network check reports the result from `ai_fdw.diagnostics`. HTTP errors such as `401` and `404` produce `ok = false`. To verify the key and model, perform an actual call to `ai.llm` or `ai.chat`.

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
`init_catalog` captures schema metadata and returns a snapshot ID. Sample rows are passed only from objects specified in `p_samples` (no more than 8 tables, `p_sample_rows` from 1 to 5). A snapshot is mandatory for Skills with `requires_snapshot`. `catalog_drift` compares the schema with the latest snapshot; if the schema changed, review the differences and refresh the snapshot before preparing another draft. `explain_generation` displays the latest function generation by full signature (a trailing `RETURNS ...` is allowed) or views by `schema.name`.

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
Use prepare for formal Skills. Inspect a non-null draft ID before applying it. If preparation stops, resolve the conflict or supply missing requirements.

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
                  knowledge_sources jsonb)
```
Model review analyzes the definition. Optimization returns an estimated plan and advice. Check any change on data.

### 6.5 LLM and Dialogues

```sql
ai.llm(p_system text, p_user text, p_profile text DEFAULT NULL,
       p_history jsonb DEFAULT '[]', p_skills text[] DEFAULT '{}')
    RETURNS TABLE(answer text, model text, profile text, finish_reason text,
                  prompt_tokens integer, completion_tokens integer, total_tokens integer,
                  latency_ms integer, applied_skills text[])
ai.llm_with_context(p_system text, p_user text, p_profile text DEFAULT NULL,
       p_history jsonb DEFAULT '[]', p_skills text[] DEFAULT '{}')
    RETURNS TABLE(answer text, model text, profile text, finish_reason text,
                  prompt_tokens integer, completion_tokens integer, total_tokens integer,
                  latency_ms integer, applied_skills text[], knowledge_sources jsonb)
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
ai.formalize_skill(p_draft jsonb, p_domain text, p_scope text, p_kind text,
     p_confirm text[], p_required text[] DEFAULT NULL, p_attributes jsonb DEFAULT '{}',
     p_source_key text DEFAULT 'source') RETURNS jsonb
ai.describe_contract(p_object text) RETURNS jsonb
ai.publish_skill(p_draft jsonb, p_version integer DEFAULT 1) RETURNS text   -- 'name@version'
```
Review the decisions and sources returned by `ai.draft_skill`. Formalization, publishing and binding are separate operations.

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
Use the separate [invoice demo](../examples/structured_query/README.md) for the next queries. Run them as its setup role.

```sql
-- Dynamic cursor (the instruction determines the schema)
BEGIN;
SELECT ai.llm_query_cursor(
  p_instruction  => 'Extract the line items, quantities, and units of measure.',
  p_document_ids => ARRAY[201,202]::bigint[], p_profile => 'invoice_demo') AS cursor_name \gset
FETCH ALL FROM :"cursor_name";
COMMIT;

-- Typed result (the caller supplies the schema and PostgreSQL computes the aggregate)
SELECT material, unit, SUM(quantity) AS total_quantity
FROM ai.llm_query(
  p_instruction  => 'Extract the line items.',
  p_document_ids => ARRAY[201,202]::bigint[], p_profile => 'invoice_demo',
  p_schema       => '[{"name":"document_id","type":"bigint"},{"name":"material","type":"text"},{"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]'::jsonb, p_skill => 'invoice-items@1')
  AS t(document_id bigint, material text, quantity numeric, unit text)
GROUP BY material, unit;
```

Semantic foreign tables use the same engine (`resource 'structured_query'`): the document source is fixed (`source`), the schema is taken from the table definition, and interpretation rules are defined by the Skill. Extraction is one-time; with `ReScanForeignScan` and unchanged parameters, rows are reused (without re-invoking the model). Projection/filter pushdown, persistent caching, and parallel scanning are not implemented. A full FDW Handler requires a built `ai_fdw.so`.

```sql
-- setup.sql already created ai.invoice_items.
SELECT material, unit, SUM(quantity) FROM ai.invoice_items GROUP BY material, unit;

-- Optional in the disposable demo. Roll back this extra table after listing models.
BEGIN;
CREATE FOREIGN TABLE ai.available_models (id text, object text, created bigint, owned_by text)
  SERVER invoice_demo_api OPTIONS (resource 'models');
SELECT id FROM ai.available_models ORDER BY id;
ROLLBACK;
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

See [secret handling](security_model.md#secrets-ir01). Enable `knowledge_text` for the profile and obtain permission from the document owner before sending material.

For the warehouse demo set both profiles to `knowledge_demo`. The next example assumes you configured `warehouse_cloud`.

```sql
SET ai.model_profile = 'warehouse_cloud';
SET ai.reviewer_profile = 'warehouse_cloud';
SET ai.knowledge_rag = on;

SELECT answer, model, finish_reason FROM ai.llm(NULL, 'Reply with one word: ready.');
SELECT ai.create_conversation('Materials accounting') AS conversation_id;
```

In DBeaver, pass the returned UUID from the dialog to `:conversation_id` via the parameters window:

```sql
SELECT ai.chat_text(CAST(:conversation_id AS uuid), 'How are materials tracked in the database?');
```

In psql, the ID can be saved without manual copying:

```sql
SELECT ai.create_conversation('Materials accounting') AS conversation_id \gset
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

**Formal Skill.** Always prepare a draft.

For a new goal, omit `p_replace`. If `draft_author.warehouse_receipts` already exists, pass `p_replace => true`. Take the number `draft_id` from the generator's response.

```sql
SELECT draft_id, ddl, assumptions, review FROM ai.prepare_func(
    'draft_author.warehouse_receipts',
    'Calculate official receipts in kilograms for one warehouse over a period. Pass the warehouse and both dates as arguments.');
```

What to look for in the response:

- Non-null `draft_id` identifies the draft to inspect.
- `draft_id` equals `NULL` — generation stopped (`needs_clarification` or `conflict`). Read the clarification in `assumptions` or use `ai.prepare_func_text`: it prints the reasons and missing decisions. A request "including drafts" contradicts the `posted` filter in the demo Skill — this is an expected conflict, not a failure.
- `review` — the LLM review verdict (`pass`/`needs_changes`/`ambiguous`) and findings. This is not an independent check.
Continue with the inspection and transaction in [steps 2 and 3](developer_guide_case_study.md). Use the returned ID as `wh_draft_id` in psql. Do not generate a second draft.
### 7.3 Creating a View

```sql
SELECT draft_id, ddl, assumptions, review FROM ai.prepare_view(
    'draft_author.posted_by_warehouse', 'Sum posted receipt quantity by warehouse_id from material.operation.');
```

Inspect the draft, apply in a transaction and compare the totals with 22 and 18 kg for March if you restrict the query to March. Across all dates the totals are 25 and 18 kg.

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
    convert_to('Material receipts are recorded in kilograms.', 'UTF8'),
    'material', 'operation');
SELECT source, excerpt FROM ai.search_knowledge('material receipts', 'user', 'material', 5);
```

Expected result: the wrapper prints the path, UUID, version, and processing status; search returns fragments with relevance scores. Re-uploading the same content by the same owner in the same package is recognized as a duplicate (`already uploaded`).

If the document was uploaded via `add_artifact`, bind it and build the index separately. The sample file is in Russian, so the search query uses Russian terms. The example continues the upload via `\lo_import` in psql:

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

**New version of the same document** via psql. Save `artifact_id` from the first upload and check the current value of `latest_version` via `ai.artifact_status`. The example expects version 1.

```sql
SELECT ai.add_artifact('warehouse-method.md',
    convert_to('Official receipts are recorded in kilograms.', 'UTF8'),
    p_artifact_id => :'artifact_id'::uuid, p_expected_version => 1);
SELECT ai.process_artifact(:'artifact_id'::uuid);
```

Expected result: a receipt with `version = 2`. If the latest version has changed, the call is rejected with a request to reload the document — this is protection against version races.

### 7.5 Creating and Using a Skill

**S1. Simple Skill from a Dialogue.** Example for psql. Verify the Skill project and reconcile facts before publication.

```sql
SELECT ai.create_conversation('Warehouse receipts') AS conversation_id \gset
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

**S2. Formal Skill.** Review the source key, confirmed decision keys and mandatory subset before using this psql template. Supply arrays in PostgreSQL text format, for example `{source,measure}`, using actual keys from the draft.

```sql
SELECT ai.formalize_skill(:'skill_draft'::jsonb, 'material', 'warehouse_summary',
  'function', :'confirm_keys'::text[], p_required => :'required_keys'::text[],
  p_source_key => :'source_key') AS reviewed \gset
SELECT jsonb_pretty(:'reviewed'::jsonb);
```

Publish only after review. If you already published version 1 above, use version 2. A role authorized to edit bindings must assign the new version separately. This example uses a new target.

```sql
SELECT ai.publish_skill(:'reviewed'::jsonb, 2);
INSERT INTO ai.skill_binding(target_schema, target_function, skill_name, skill_version)
VALUES ('draft_author', 'warehouse_summary', 'warehouse-notes', 2);
```

For a complete working definition, inspect the installed `material-receipts@1` and the monthly report walkthrough.

**Usage in Dialogue and Generation.** In `chat` and `llm`, you can pass `p_skills => ARRAY['material-receipts@1']`. `prepare_*` uses the target binding from `ai.skill_binding`. `draft_skill_from_artifacts` receives the Skill name and, when augmenting an existing Skill, an explicit `p_base_version`.

### 7.6 Optimization and Republishing

```sql
BEGIN READ ONLY;
SELECT plan, advice, documentation_sources, knowledge_sources
FROM ai.optimize_query_with_context(
    'SELECT draft_author.warehouse_receipts(1, DATE ''2026-03-01'', DATE ''2026-04-01'')',
    'Assess the plan and propose a change that preserves the measure, filters, and boundaries.',
    NULL, 'draft_author.warehouse_receipts(integer,date,date)');
COMMIT;

-- Apply the optimization through a new draft.
SELECT draft_id, ddl FROM ai.prepare_func('draft_author.warehouse_receipts',
    'Preserve the total of official receipts for the warehouse and the interval [start, end). Move the filtering into the eligible CTE.',
    true);
-- Repeat the inspection and transaction from section 7.2.
```

Advice does not change the function. Compare results and plans before accepting a replacement.

### 7.7 Extracting Data from Documents (Structured Query)

The [standalone invoice demo](../examples/structured_query/README.md) sets up the documents, profile, server and Skills. It exercises the dynamic cursor, typed `ai.llm_query`, semantic foreign tables and explicit materialization with the same input. See [Structured Query](structured_query.md) for signatures, result validation and the run journal.
## 8. Diagnostics

### 8.1 Common Observations

| Observation | What to Check |
| --- | --- |
| `401` from API | key, its expiration date, and binding to the profile. Verify the authorized request via `ai.llm` or `ai.chat` |
| `404` from API | final route `/v1/chat/completions` and the presence of a configured model ID at the provider |
| `Access denied to authenticated model profile` | the role must have the necessary privileges on the SQL API and be allowed for the specific profile |
| `Authenticated model request failed` | network availability from the PostgreSQL server and trust in the HTTPS certificate |
| `finish_reason: length` | generation limit in the profile and request format. For models with thinking, account for reasoning tokens if the provider includes them in the limit |
| `invalidated` | Inspect `detail`, reconcile changed requirements or schema and prepare a fresh draft |
| Transport connection failed (08006) | the model endpoint is unavailable **from the PostgreSQL server** (network/address). Check `ai_fdw.diagnostics('<server>')` and inspect the server configuration and network path |
| No USAGE / allowed mapping | the role must have `USAGE ON FOREIGN SERVER` and USER MAPPING (or an explicit `allow_public_mapping=true` server). Check the effective role after `SET ROLE` |
| Result schema mismatch | for `ai.llm_query`, the model returned a schema different from the required one (`schema jsonb`), or the column definition list is incompatible. Align `schema` and `AS t(...)` |
| Truncated model response | `finish_reason ≠ stop` — the response was rejected as incomplete; increase the profile's `max_tokens` |
| Row references unknown document_id | the model returned `document_id` outside the requested set — the engine rejects the row (source membership check) |

### 8.2 Error Messages

| Message | Cause and Action |
| --- | --- |
| `Unknown model profile: <name>` | profile is not registered or the name in `SET`/`p_profile` differs. Check `SELECT profile FROM ai.model_profile` |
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
| `Multiple formal Skills govern <target>` | more than one formal Skill is bound to the target. Keep only one binding |
| `No catalog snapshot for schema <name>` | execute `ai.init_catalog('<schema>')` |
| `Conversation has no user messages` | `draft_skill` requires at least one user turn without user materials |

## 9. Reproducible checks

Run the offline checks in section 2 and the [Structured Query tests](compatibility.md). See the [agent guide](../AGENTS.md).
