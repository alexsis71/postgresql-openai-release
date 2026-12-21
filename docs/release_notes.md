# 0.4.9 — formal requirements from conversation

**Fresh installation only.** Use a new database. This release does not ship upgrade scripts for earlier versions.

- Review sourced decisions from ai.draft_skill and use ai.formalize_skill to build a formal Skill from explicit selections. Publish and bind separately.
- Preflight inherits confirmed values without treating paraphrases as changes.
- ai.describe_contract describes functions and views.
- Breaking change since 0.4.7: ai.skill_verification and mandatory independent receipts have been removed. Adapt callers using verification. Test output against trusted data before committing.
- [Fresh installation](../README.md) · [Russian walkthrough](ru/grs_monthly_report.md)

> **0.4.9:** [Current instructions](../README.md). The following material documents the workflow through 0.4.7.

# postgresql_openai 0.4.7

Version 0.4.7 adds profile-scoped reasoning controls. Use ai.set_reasoning to override the mode for the current transaction or ai.set_model_profile_reasoning to save a default. Configure each profile with the modes accepted by its endpoint.

The SQL upgrade from 0.4.6 preserves existing profile options and uses ai_fdw 0.2.0. On PostgreSQL 17.12, 22 reasoning checks passed on a new installation, 22 after upgrade, and 142 regression checks passed. The mock verified the actual API request and zero HTTP requests for rejected modes.

[Русская версия](ru/release_notes.md)

[Previous release v0.4.6](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.6)
