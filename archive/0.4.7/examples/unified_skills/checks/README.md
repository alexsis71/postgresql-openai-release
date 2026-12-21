> **Archive for 0.4.7. Commands require the full older checkout. Do not run these examples on 0.4.9.** [v0.4.7](https://github.com/alexsis71/postgresql-openai-release/tree/v0.4.7)

# Independent verification of warehouse receipts

[По-русски](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/examples/unified_skills/checks/README.ru.md)

The warehouse needs the quantity of posted receipts in kilograms for one warehouse and the half-open period `[start, end)`. Empty results return zero and null inputs return null. The synthetic schema, canonical seed and the formal Skill are installed by the [warehouse demo](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#2-quick-start). The [warehouse case study](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide_case_study.md) also shows how to load, search and confirm domain knowledge.

Use the public checkout, Python 3.10+, Docker, a disposable demo PostgreSQL container with the release extensions available, and a model endpoint accessible from it. Commands below assume the container is `my-pg`. The installer provisions the synthetic author role and a schema-only catalog snapshot. The binding script publishes `material-receipts@2` with the original decisions and checks and pins the public fixture package by SHA-256. Run setup once.

```sh
docker exec my-pg createdb -U postgres knowledge_layer_demo
docker cp examples my-pg:/tmp/examples
docker cp synthetic_lab my-pg:/tmp/synthetic_lab
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -f /tmp/examples/release/install_demo.sql \
  -f /tmp/examples/unified_skills/checks/bind_public_receipts.sql
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -v model_base_url=https://MODEL_HOST/v1 -v model_id=MODEL_ID \
  -f /tmp/examples/release/configure_demo_model.sql
```

For an authenticated provider, configure the model API key and only the authorized roles using the [release model setup](https://github.com/alexsis71/postgresql-openai-release/blob/v0.4.7/docs/developer_guide.md#2-quick-start). Then pull the pinned PostgreSQL fixture image. The verifier runs it with networking disabled, takes the candidate from PostgreSQL, checks the package and fixture digests, and uses the committed independent expectations.

```sh
docker pull postgres@sha256:a77aa70e641402a21411b92b721c58d10f23b50ae5fdd2333efd22d166e1e5f7
```

## Negative control

```sh
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -f /tmp/examples/unified_skills/checks/negative_receipts.sql
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo \
  --function 'draft_author.warehouse_receipts(integer,date,date)'
```

The candidate compiles and passes P6, which checks structure. It omits the `posted` filter, so P4b `m02-1` gets **17.5 kg** against the fixed expectation of **11.5 kg**. The final result is `FAIL` with exit code 1. The installed-object mode emits a result without writing draft verification evidence.

## Prepare, verify and apply

```sh
docker exec my-pg psql -X -U postgres -d knowledge_layer_demo \
  -f /tmp/examples/unified_skills/checks/prepare_receipts.sql
```

Record the draft ID. If the model or the preflight stops preparation, read the reported cause. A draft can be verified only after successful preparation. As `knowledge_author`, inspect the draft using `ai.check_draft_text(DRAFT_ID)` and the draft's `ddl`. Before verification the expected status is `awaiting trusted evidence`.

```sh
python -B scripts/unified_verify.py --container my-pg --database knowledge_layer_demo --draft DRAFT_ID
```

Only the trusted operator with permission to write `ai.skill_verification` runs this command. Model generation and draft authors receive no ability to change the package or write evidence. When the current draft has a valid PASS, connect to the warehouse database and apply as the author. Replace `DRAFT_ID` with the actual number.

```sql
SET ROLE knowledge_author;
SELECT ai.check_draft_text(DRAFT_ID);
SELECT ai.apply_draft_text(DRAFT_ID);
SELECT draft_author.warehouse_receipts(1, DATE '2026-03-01', DATE '2026-04-01') AS result_kg,
       (SELECT sum(quantity) FROM material.operation
        WHERE warehouse_id = 1 AND operation_type = 'receipt' AND status = 'posted'
          AND operation_date >= DATE '2026-03-01' AND operation_date < DATE '2026-04-01') AS source_kg;
RESET ROLE;
```

The result and the direct source query should both give **22 kg**. A revised draft, changed policy or stale evidence requires a new verification. The public package covers this function. The original development packages for the other case-study objects are described in the case study.
