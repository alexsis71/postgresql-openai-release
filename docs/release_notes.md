# postgresql_openai 0.4.7

Version 0.4.7 adds profile-scoped reasoning controls. Use ai.set_reasoning to override the mode for the current transaction or ai.set_model_profile_reasoning to save a default. Configure each profile with the modes accepted by its endpoint.

The SQL upgrade from 0.4.6 preserves existing profile options and uses ai_fdw 0.2.0. On PostgreSQL 17.12, 22 reasoning checks passed on a new installation, 22 after upgrade, and 142 regression checks passed. The mock verified the actual API request and zero HTTP requests for rejected modes.

[Русская версия](ru/release_notes.md)

[Previous release v0.4.6](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.6)
