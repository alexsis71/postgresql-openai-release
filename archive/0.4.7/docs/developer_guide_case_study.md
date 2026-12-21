> **Archive for 0.4.7. Commands require the full older checkout. Do not run these examples on 0.4.9.** [v0.4.7](https://github.com/alexsis71/postgresql-openai-release/tree/v0.4.7)

# Practical Case — Warehouse Receipt Report

[Русская версия](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/ru/developer_guide_case_study.md)

Run the [public warehouse verification walkthrough](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/checks/README.md) for an executable version of scenario 3. It binds a public fixture as `material-receipts@2`. The original scenario below describes the formal policy and verification steps; its `@1` package and the scenario 6 replacement package are development assets.

This case uses the synthetic warehouse demo. Scenarios 1–6 build and verify a receipts report. Scenario 7 uses Structured Query to extract items from text invoices. The trusted verifier and invoice fixtures are available in the source checkout. [Developer guide](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md)

> **Warehouse Manager:** “When we close the month, I want to see how much material came into the warehouse. Tell me how many receipts are still in draft and show me the list.”

Clarify which receipts count, which units to use, and where the reporting month ends.

## Case Map

| Scenario | What you do | What you get | Reference |
| --- | --- | --- | --- |
| 1 | Analyze the request | Refined rules and data reconciliation | [6.5](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#65-llm-and-dialogues) |
| 2 | Load the methodology | Document in search, simple Skill, knowledge suggestion | [6.7](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#67-knowledge-layer), [7.4–7.5](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#74-adding-external-documents) |
| 3 | Prepare the function | Draft → attestation `PASS` → applied function | [6.3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#63-function-and-view-generation), [7.2](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#72-creating-a-function) |
| 4 | Create the view | List of receipt drafts | [7.3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#73-creating-a-view) |
| 5 | Hand over to the owner | Provenance, review, plan assessment | [6.2](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#62-catalog), [6.4](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#64-review-and-optimization) |
| 6 | Change the rule | New version of the formal Skill and binding | [7.5 S2](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#75-creating-and-using-a-skill) |
| 7 | Extract data from documents | Typed rows from invoices (cursor / `llm_query` / external table) | [6.8](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#68-structured-query-and-transport), [7.7](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#77-extracting-data-from-documents-structured-query) |

## Preparation

What you will need:

- a fresh demo database and model profile (steps 1–2 below);
- an OpenAI-compatible API accessible **from the PostgreSQL server**;
- for scenarios 3 and 6 — Docker for the isolated verifier. Use the linked public walkthrough for scenario 3. Scenario 6 describes the developer workflow for changing the formal package;
- the name of the container with the demo database (in the commands below — `my-pg`).

1. As the demo administrator, create a fresh database and run [install_demo.sql](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/release/install_demo.sql) and [configure_demo_model.sql](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/release/configure_demo_model.sql). The demo installs the synthetic data, catalog snapshots, and the binding to `material-receipts@1`. For an authenticated endpoint, [configure the API key](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/security_model.md#secrets-ir01) for `knowledge_author`.

2. In the administrator session, check local setup and grant the missing read privilege for the usage journal in the release demo. The journal's `INSERT … RETURNING id` uses that privilege.

```sql
SELECT * FROM ai.check_environment();
GRANT SELECT ON ai.llm_usage TO knowledge_author;
```

The first four checks should return `ok = true`. `embedding_profile` may be false. In that case, documentation search uses full-text search. The demo author does not have EXECUTE on `ai.check_environment(boolean)`.

3. Open a session as `knowledge_author` in DBeaver or psql. Run SQL blocks as that role unless a step names the administrator or verifier. Replace placeholders with values returned by earlier steps. In DBeaver, copy those values from the results pane. In psql, `\gset` stores a one-row result in variables.

```sql
SET ai.model_profile = 'knowledge_demo';
SET ai.reviewer_profile = 'knowledge_demo';
SET ai.knowledge_rag = on;
```

## 1. Analyze the requirements and verify available data

Why this step: the model must not guess rules. First, determine what data exists in the database and which decisions are missing, then obtain explicit answers from the process owner.

**Step 1. Verify the connection to the model.** `ai.llm` is suitable for a one-off question. The response table should display the selected model and `finish_reason = stop`.

```sql
SELECT answer, model, finish_reason
FROM ai.llm(NULL, 'Reply with one word: ready.');
```

**Step 2. Initiate a dialogue for the task.** The first call returns a UUID. Copy it and use it for all turns in the case.

```sql
SELECT ai.create_conversation('Warehouse month-end close') AS conversation_id;

SELECT ai.chat_text('<DIALOG_UUID>'::uuid,
    'The warehouse manager wants to know how much material arrived during the month and which receipts are still drafts. Which tables and fields are available? What should we clarify with the warehouse manager before writing SQL?');
```

Look for `material.operation` and the fields `warehouse_id`, `operation_date`, `operation_type`, `status`, `quantity` in the response. The catalog snapshot provides the model with information about the database structure. Verify report rules separately with the process owner and the approved Skill.

**Step 3. Verify the response against the DB using standard SQL.** In a fresh demo, warehouse 1 in March has three rows of `receipt / posted`, one `receipt / draft`, and one `consumption / posted`.

```sql
SELECT operation_type, status, count(*) AS operation_count
FROM material.operation
WHERE warehouse_id = 1
  AND operation_date >= DATE '2026-03-01'
  AND operation_date < DATE '2026-04-01'
GROUP BY operation_type, status
ORDER BY operation_type, status;
```

Expected result:

| operation_type | status | operation_count |
| --- | --- | --- |
| consumption | posted | 1 |
| receipt | draft | 1 |
| receipt | posted | 3 |

Confirm the reporting rules with the warehouse manager.

> **Warehouse Manager:** “Show kilograms for each warehouse separately. Only count posted receipts in the total. Give me a separate list and count for drafts. For March, include receipts dated March 1 through March 31. Anything dated April 1 goes into the next report. If nothing came in that month, show zero.”

**Developer specification.** The function takes a warehouse ID and two dates. Pass `2026-03-01` and `2026-04-01` for March. Include the start date, exclude the end date, and filter for operations of type `receipt` with status `posted`. When all inputs are present and no rows match, return `0`. When any input is `NULL`, return `NULL`. This distinguishes a missing input from zero receipts for a valid period.

**Checkpoint.** Keep the conversation UUID, the agreed reporting rules, and the function specification. In scenario 3, check the rules against `material-receipts@1`.

## 2. Upload the methodology and use it in a dialogue and Skill

Why this step: rules should not live only in the dialogue. The document goes into search, the working procedure goes into a simple Skill, and formal computation decisions remain in `material-receipts@1`.

**Step 1. Save the obtained rules as a document.** This example uploads, binds to `material.operation`, and indexes a small Markdown file. Copy the document UUID from the receipt. Repeating with the same package name, path, and content reuses the version.

```sql
SELECT ai.import_artifact_text('warehouse-case', 'month-end-method.md',
    convert_to($md$
# Закрытие месяца на складе
Официальные поступления материала суммируются в килограммах. Учитываются
только проведённые операции поступления одного склада. Граница начала
периода включена, граница конца исключена. Пустая сумма равна нулю.
Черновики поступлений сверяют отдельно до закрытия смены.
$md$, 'UTF8'), 'material', 'operation');

SELECT source, excerpt
FROM ai.search_knowledge('черновики поступлений', 'user', 'material', 5);
```

Expected result: the wrapper prints the path, document UUID, version, and processing status `ready`; search returns the uploaded fragment. For batch uploads and file formats, see the [materials guide](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/knowledge_layer/materials/warehouse-method.md). Searching technical documentation works via the same API with collection `system`, if the administrator uploaded the corpus according to the [release instructions](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/README.md#more-information).

**Step 2. Allow using the document in the dialogue.** In the example, the document belongs to you, contains synthetic data, and can be passed to the model. The second argument `NULL` leaves the document without an assigned reader role.

```sql
SELECT ai.set_artifact_access('<DOCUMENT_UUID>'::uuid, NULL, true);

SELECT ai.chat_text('<DIALOG_UUID>'::uuid,
    'What does the uploaded procedure say about draft receipts and shift closing? Compare it with the confirmed rules for official receipts.');
```

The response should separate the composition of the official indicator and the working reconciliation procedure. If you need to ensure that exactly your document was passed, check the link in the history:

```sql
SELECT DISTINCT s->>'collection' AS source_collection,
       s->>'artifact_id' AS artifact_id
FROM ai.message AS m
CROSS JOIN LATERAL jsonb_array_elements(m.knowledge_sources) AS s
WHERE m.conversation_id = '<DIALOG_UUID>'::uuid
  AND m.role = 'assistant'
  AND s->>'artifact_id' = '<DOCUMENT_UUID>';
```

Expected result: one line with `source_collection = 'user'` and the UUID of your document. Without permitted model transmission (`model_access`), the response would not rely on the material, and the link in the history would not appear.

**Step 3. Save the draft handling rule as a simple Skill.** In the dialogue, explicitly confirm the rule on your behalf. Then request a draft Skill and read its text.

```sql
SELECT ai.chat_text('<DIALOG_UUID>'::uuid,
    'I confirm this rule for developers: review draft receipts separately before closing the shift. Exclude them from official receipts.');

SELECT ai.draft_skill_text('<DIALOG_UUID>'::uuid, 'warehouse-month-end-notes', 'material');
```

Expected result: the wrapper prints `Skill draft for warehouse-month-end-notes (<id>)`, description, instructions, catalog objects, and the next step hint. The draft is extracted only from turns without user materials; proposed facts remain drafts until a human confirms them. If the draft transmits the rule without added conditions, publish it and try it in the dialogue. On a second run, choose a new Skill name or use the already published version.

```sql
SELECT ai.publish_skill_text('<SKILL_DRAFT_UUID>'::uuid, 1);

SELECT ai.chat_text('<DIALOG_UUID>'::uuid, 'How should we reconcile drafts before month-end closing?',
    p_skills => ARRAY['warehouse-month-end-notes@1']);
```

Expected result: line `Published Skill warehouse-month-end-notes@1`; the dialogue response follows the confirmed procedure.

**Step 4. (Optional) Transfer information from the methodology to the Skills registry.** The methodology from step 1 is the source for knowledge suggestions. `draft_skill_from_artifacts` reads current search versions of documents and returns numbered `suggestions` and `missing_knowledge`. It calls the model via profile `ai.model_profile` (or explicit `p_profile`): the profile must have `knowledge_text`, and the document must have permitted model transmission. The call requires 1 to 8 documents, and each must have a search fragment.

```sql
SELECT ai.draft_skill_from_artifacts_text('material-receipts',
    ARRAY['<DOCUMENT_UUID>'::uuid], 1);
```

Expected result: the wrapper prints `Skill proposal for material-receipts (<proposal_id>)`, numbered items, and missing knowledge. Copy `proposal_id` and the numbers of suitable items. Publishing suggestions to a new version requires that the caller owns all source materials, and explicit consent for disclosure:

```sql
SELECT ai.publish_knowledge_skill_text('<PROPOSAL_UUID>'::uuid, ARRAY[1], 2, true);
```

Expected result: line `Published Skill material-receipts@2`. Transferred items are saved as **proposed** (`proposed`) with links to sources — formal decisions `material-receipts@1` do not change them, and the target binding remains on version 1. For explicit confirmation of selected items by the owner, there is `confirm_knowledge_skill_text` — it publishes them with status `confirmed` and reminds to check bindings; for formal decisions, confirmation is allowed only together with a new version and a verification package (scenario 6). If the base Skill version changed after creating the suggestion, the call will be rejected with `Base Skill changed; generate a new proposal` — form the suggestion again.

The document is available for search, the simple Skill is available for reusing the instruction in dialogues. Formal computation requirements in the next scenario are set by a separate `material-receipts@1`, installed in the demo database. The machine-readable route performs the same actions via `draft_skill_from_artifacts` → `accept_knowledge_proposals` → `publish_skill` ([guide, 7.5 S3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#75-creating-and-using-a-skill)).

**Checkpoint:** the methodology is searchable via `search_knowledge`, `warehouse-month-end-notes@1` is published. If you performed step 4 — `material-receipts@2` contains proposed facts, but the binding `draft_author.warehouse_receipts` still points to version 1.

## 3. Prepare the function, verify, and apply

Why this step: the managed target does not accept SQL on faith. The generator prepares a draft, the trusted executor cross-checks it against the pinned package, and only the current `PASS` enables application.

**Step 1. Check what happens when the request conflicts with the rule.** In a test prompt, ask the generator to include drafts in the official total. This conflicts with the rule the warehouse manager confirmed.

```sql
SELECT ai.prepare_func_text('draft_author.warehouse_receipts',
    'Calculate receipts for the warehouse over a period, including drafts.', true);
```

Expected result: generation is stopped, `draft_id = NULL`. The wrapper prints the reason: a request with "including drafts" contradicts the confirmed filter `status = posted` in `material-receipts@1` — this is `conflict`, expected behavior, not a failure. A broad request "How many transactions were there?" without a measure and filter yields `needs_clarification` with a list of missing decisions. Both outcomes create nothing; fix the request wording, not the rule.

**Step 2. Prepare the function with a correct request.** The target `draft_author.warehouse_receipts` is already bound to `material-receipts@1`. If the function exists in your database, pass `true` as the third argument to prepare a replacement.

```sql
SELECT ai.prepare_func_text('draft_author.warehouse_receipts',
    'Calculate official receipts in kilograms for one warehouse over a period. The arguments are the warehouse (integer), start date (date), and end date (date). Sum posted receipts, including the start date and excluding the end date. Return 0 for an empty set. Return NULL if any input is NULL. Return numeric.');
```

Expected result: the wrapper prints `Draft <id> prepared for draft_author.warehouse_receipts(integer,date,date)`, the request interpretation, and assumptions. When a draft number appears, read the DDL and remember its `draft_id`. The `review` field (verdicts `pass` / `needs_changes` / `ambiguous`) is an LLM opinion, not an independent check; review it after the evidence.

**Step 3. Check the draft status and snapshot freshness.** Before verification, evidence is missing:

```sql
SELECT ai.check_draft_text('<DRAFT_ID>'::bigint);
```

Expect `awaiting trusted evidence`. Statuses `check_draft_text`: `not configured` (no binding), `awaiting trusted evidence` (verification not started), `stale draft or Skill` (DDL or binding changed — draft cannot be applied), `invalid PASS evidence` (evidence does not cover all checks) or the verdict itself.

Ask the administrator to compare the live schema with the catalog snapshot. Proceed when the result contains `"status": "ok"` and `"drift": false`:

```sql
SELECT jsonb_pretty(ai.catalog_drift('material'));
```

Proceed when the result contains `"status": "ok"` and `"drift": false`. If the snapshot has drifted or is missing, have the administrator refresh it with `SELECT ai.init_catalog('material');` using the configured model profile.

**Step 4. Pass this ID to the trusted verifier.** It runs the command **from the original repository** and specifies the container and database where the draft is stored. Replace `my-pg` and `knowledge_layer_demo` if your connection is named differently.

```powershell
$draftId = Read-Host 'Draft ID'
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo --draft $draftId
```

The verifier uses a separate isolated PostgreSQL instance and pinned expectations (the default package is `examples/unified_skills/checks`; it necessarily includes properties P4b and P6). It prints JSON with the result of each property and a verdict `PASS` / `FAIL` / `INCONCLUSIVE` / `UNSUPPORTED` / `ERROR` and writes evidence to `ai.skill_verification`. The author role reads the evidence but does not write it. After `PASS`, apply the same draft:

```sql
SELECT ai.check_draft_text('<DRAFT_ID>'::bigint);   -- expect PASS
SELECT ai.apply_draft_text('<DRAFT_ID>'::bigint);
```

Expected result: `check_draft_text` prints `PASS` and a hint to apply the draft; `apply_draft_text` — the `Draft <id>: applied (draft_author.warehouse_receipts(integer,date,date))` string. Without a valid `PASS`, application will return `verification_required`. If results diverge from the contract, prepare a new draft and verify its new ID — old evidence is not reused. For a public run, use the [walkthrough with the public fixture](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/checks/README.md).

**Step 5. Check the number on the source data.** In a fresh demo database, both columns should show `22` (10 + 5 + 7 kg of completed receipts). Manual reconciliation helps explain the result to business users. The independent package from the previous step separately checks the function's behavior on other data.

```sql
SELECT draft_author.warehouse_receipts(1, DATE '2026-03-01', DATE '2026-04-01') AS result_kg,
       (SELECT coalesce(sum(quantity), 0)
        FROM material.operation
        WHERE warehouse_id = 1
          AND operation_type = 'receipt'
          AND status = 'posted'
          AND operation_date >= DATE '2026-03-01'
          AND operation_date < DATE '2026-04-01') AS source_kg;
```

**Checkpoint:** `result_kg = source_kg = 22`; in `ai.skill_verification` there is `PASS` for this `draft_id`; the function is created in schema `draft_author`.

## 4. Create a separate view for drafts

Why this step: drafts are a separate list without a formal policy. A simple draft is sufficient for this purpose: independent verification evidence is not required for it, but the `prepare → apply` path preserves provenance.

The view has no call arguments. The period and warehouse are specified in the query to it. A new purpose without formal binding is used here. Read the DDL and substitute the ID of **this** draft into `apply_draft_text`.

```sql
SELECT ai.prepare_view_text('draft_author.draft_receipts_demo',
    'Create a view over material.operation. Include only receipt operations with status draft. Return the columns id, warehouse_id, operation_date, and quantity. Use no joins, grouping, or date restriction.');

SELECT ai.apply_draft_text('<VIEW_DRAFT_ID>'::bigint);

SELECT id, operation_date, quantity
FROM draft_author.draft_receipts_demo
WHERE warehouse_id = 1
  AND operation_date >= DATE '2026-03-01'
  AND operation_date < DATE '2026-04-01';

SELECT count(*) AS draft_count
FROM draft_author.draft_receipts_demo
WHERE warehouse_id = 1
  AND operation_date >= DATE '2026-03-01'
  AND operation_date < DATE '2026-04-01';
```

Expected result: `prepare_view_text` prints `Draft <id> prepared for draft_author.draft_receipts_demo`; application — `Draft <id>: applied (...)`. In a fresh demo, the query returns one row — the `id = 4` operation from `2026-03-25` (8 kg), and `draft_count` equals `1`. If the view already exists, pass `p_replace => true` for the new draft. For a simple unmanaged purpose, immediate `ai.make_view` is also acceptable ([guide, 7.3](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#73-creating-a-view)). Verification of a **managed** view is performed via `--draft`, as for a function; an example of such a purpose in the release demo is `draft_author.completed_by_type`, and its published version is verified by `--view draft_author.completed_by_type`.

**Checkpoint:** the view is created, the draft list and counter match the source data (one row, `draft_count = 1`).

## 5. Share the report and keep the verification record

Show the warehouse manager the total in kilograms and the list of drafts. Give the team maintaining the report the function SQL, the rule version, and the independent verification result. Run the following provenance queries as the demo administrator. Then return to the author session for Review and optimization.

```sql
SELECT generation_id, created_at, signature, applied_skills, review
FROM ai.explain_generation('draft_author.warehouse_receipts(integer,date,date)');

SELECT candidate_sql, provenance
FROM ai.export_draft('<DRAFT_ID>'::bigint);
```

Expected result: `explain_generation` returns the latest generation by the full function signature or by the `schema.name` view — with applied Skills (`material-receipts@1`) and review. `export_draft` outputs the exact SQL and origin (profile, model, prompt and snapshot fingerprints, applied Skills). The logging side of model calls is in `ai.llm_usage`.

Additionally, after publication, ask the model to explain the function and evaluate the plan. The review may suggest a change; it can only be applied as a new draft with verification (steps 2–4 of scenario 3).

```sql
SELECT ai.review_function_text('draft_author.warehouse_receipts(integer,date,date)'::regprocedure);

BEGIN READ ONLY;
SELECT ai.optimize_query_text(
    $$SELECT draft_author.warehouse_receipts(1, DATE '2026-03-01', DATE '2026-04-01')$$,
    'Assess the plan and identify what to check as the table grows.',
    p_function => 'draft_author.warehouse_receipts(integer,date,date)'::regprocedure);
COMMIT;
```

Expected result: `review_function_text` prints the LLM review verdict and a separate line `Independent verification: PASS` (the certificate is valid as long as the definition and binding have not changed). The optimizer does not change anything in the database: it returns an estimated plan and advice on it, without executing the query.

## 6. When a Rule Changes: A New Version of the Formal Skill

The warehouse manager changes the rule: “Starting next month, count every receipt in the total, including the ones still in draft.” For the developer, this changes the `status` rule in `material-receipts`. Publish a new contract version before changing the function.

1. Prepare the JSON for the new version using `material-receipts@1` as a template (full declarations are in [`examples/unified_skills/skills.sql`](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/skills.sql)): update `unified.facts` (the agreed decision value + source), preserve all mandatory decisions, and specify a new verification package with the current SHA-256 covering the changed decision. Publish via a trusted operation: `SELECT ai.publish_skill(<FULL_JSON>::jsonb, <NEW_VERSION>);`. The publication area rejects multiple confirmed values for a single decision. If you performed the additional step 4 of scenario 2, version 2 is already occupied by a knowledge proposal — publish the next free version (for example, 3) and bind to it in step 2.
2. As the administrator, update the binding to the version you published. Replace `<NEW_VERSION>` with that number.

```sql
UPDATE ai.skill_binding
SET skill_version = <NEW_VERSION>
WHERE target_schema = 'draft_author'
  AND target_function = 'warehouse_receipts'
  AND skill_name = 'material-receipts';
```

3. Changing the binding invalidates old attestations: `check_draft_text` will show `stale draft or Skill`, and `apply_draft` — `verification_required`. Prepare a new draft (`prepare_func_text` with the new wording), run the trusted executor against the new `draft_id`, and apply after `PASS`.
4. The old version remains in the registry; rolling back the contract means reverting the binding to `material-receipts@1` (also a trusted operation).

Regression is visible without an LLM. If, on a database copy, the function definition diverges from the contract, the executor will catch it:

```powershell
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo --function 'draft_author.warehouse_receipts(integer,date,date)'
```

With the version 1 contract active, a function without the `status = 'posted'` filter yields `FAIL` for property P4b with the expected and actual values; after fixing, repeat the same command. `UNSUPPORTED` — object admission denial, `ERROR` — preparation or execution failure, `INCONCLUSIVE` — most often a catalog mismatch with the snapshot (update `init_catalog`).

## 7. Extract structured data from invoices

> **Warehouse Manager:** “The supplier sends invoices as plain text. Show me the material, quantity, and unit on each line. Then give me totals by material and unit.”

Follow the [standalone public invoice demo](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/structured_query/README.md) in a separate database.

## If something goes wrong

| Observation | Action |
| --- | --- |
| `42501` on `ai.check_environment()` | Run local diagnostics in the demo administrator session. Use `ai.llm` to check the author connection. |
| `401` / `404` from API | key, route `/v1/chat/completions` and model ID; verify with actual `ai.llm` ([guide, 8.1](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#81-common-observations)) |
| `finish_reason = length` | raise `max_tokens` of the profile; for thinking models, reasoning tokens may count toward the limit |
| `Access denied to authenticated model profile` | roles require SQL API permissions and profile permission (`ai.set_model_profile_roles`) |
| `No permitted Knowledge Layer model profile` | the profile lacks `knowledge_text` (for images — `knowledge_vision`); enabled by the administrator |
| `draft_id = NULL` | `needs_clarification` / `conflict` — refine the query wording, do not change the rule |
| `verification_required` | no valid `PASS` for this `draft_id`: run `unified_verify.py` |
| `stale draft or Skill` | DDL or binding changed — new draft and new validation |
| `INCONCLUSIVE` at the validator | `ai.catalog_drift('material')` and update of `ai.init_catalog('material')` by the administrator |
| `Artifact not available` | the document belongs to another role — work as the owner |
| `Base Skill changed; generate a new proposal` | the suggestion is outdated — regenerate it |
| `Specify a Skill and 1 to 8 readable, model-enabled artifacts` | knowledge suggestions require 1–8 documents with permitted model transmission |
| `Each selected artifact must have searchable excerpts` | the document is not indexed — perform `ai.index_artifact` or `ai.process_artifact` |
| `Specify the base version of the existing Skill` | for an existing Skill, specify an explicit `p_base_version` |
| `Conversation has no user messages` | the dialogue contains no user turns without user materials — add a prompt |
| Transport connection failed (08006) | the model endpoint is unavailable from the PostgreSQL server; check `ai_fdw.diagnostics('<SERVER>')`, there is no hidden fallback |
| Result schema mismatch | for `ai.llm_query`, align `schema jsonb` and the column definition list `AS t(...)` |
| Row references unknown document_id | the model returned `document_id` outside the requested set — the engine rejects the row |

The complete message reference is in [section 8 of the guide](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#8-diagnostics).

---

**Case summary.** The March report for warehouse 1 shows 22 kg of posted receipts and one draft. The maintenance team gets the function SQL, the rule version, and the `PASS` record. In the invoice scenario, compare the extracted items with the original documents even when type validation passes.
