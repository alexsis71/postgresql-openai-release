# Roadmap / Дорожная карта

This is a direction of work, not a release schedule or a commitment to implement every idea.

## Current baseline

`postgresql_openai` 0.4.9 and `ai_fdw` 0.2.0 provide unified transport, PostgreSQL-native access controls, knowledge and Skills, controlled SQL generation, and Structured Query through a cursor, typed function and semantic foreign tables. See the [compatibility matrix](docs/compatibility.md) and [warehouse walkthrough](docs/developer_guide_case_study.md).

## Near term

- Maintain the warehouse and invoice examples alongside the supported SQL API.
- Collect feedback from users on installation, SQL interfaces and real document use cases.
- Improve examples of explicit materialization and document the number of model calls.

## Candidate developments

- Source evidence: optional references to supporting excerpts, checked against the actual input snapshot. This does not by itself prove correct interpretation.
- Clearer policies for repeated scans, freshness and explicit reuse of extracted results.
- Additional PostgreSQL versions and platforms after validation.
- PGXN distribution, subject to licensing and packaging requirements.

Automatic cross-query caching, semantic filter or aggregate pushdown, parallel scans and nontransactional audit are not current commitments. Evaluate them against practical needs and correctness requirements.

## По-русски

Ближайшие задачи — сопровождение примеров по складу и накладным, воспроизводимые проверки SQL, обратная связь пользователей и примеры явной материализации. Перспективные направления — проверяемая привязка к фрагментам источника, политика повторного использования результатов и расширение проверенных платформ. Сложные оптимизации FDW не являются обязательствами на ближайший релиз.

[Share a use case or suggestion / Предложить сценарий](https://github.com/alexsis71/postgresql-openai-release/issues).
