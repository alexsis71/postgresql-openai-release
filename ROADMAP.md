# Roadmap / Дорожная карта

This is a direction of work, not a release schedule or a commitment to implement every idea.

## Current baseline

`postgresql_openai` 0.4.6 and `ai_fdw` 0.2.0 provide unified transport, PostgreSQL-native access controls, knowledge and Skills, controlled SQL generation, and Structured Query through a cursor, typed function and semantic foreign tables. See the [compatibility matrix](docs/compatibility.md) and [public warehouse verification package](examples/unified_skills/checks/README.md).

## Near term

- Make the public quick start self-contained, including a small document extraction example and reproducible expected results.
- Improve public availability of the tools and evidence needed to reproduce independent SQL verification, subject to licensing decisions.
- Collect feedback from users on installation, SQL interfaces and real document use cases.
- Improve examples of explicit materialization and document the number of model calls.

## Candidate developments

- Source evidence: optional references to supporting excerpts, checked against the actual input snapshot. This does not by itself prove correct interpretation.
- Clearer policies for repeated scans, freshness and explicit reuse of extracted results.
- Additional PostgreSQL versions and platforms after validation.
- PGXN distribution, subject to licensing and packaging requirements.

Automatic cross-query caching, semantic filter or aggregate pushdown, parallel scans and nontransactional audit are not current commitments. Evaluate them against practical needs and correctness requirements.

## По-русски

Ближайшие задачи — самостоятельное публичное демо, воспроизводимые проверки SQL, обратная связь пользователей и примеры явной материализации. Перспективные направления — проверяемая привязка к фрагментам источника, политика повторного использования результатов и расширение проверенных платформ. Сложные оптимизации FDW не являются обязательствами на ближайший релиз.

[Share a use case or suggestion / Предложить сценарий](https://github.com/alexsis71/postgresql-openai-release/issues).
