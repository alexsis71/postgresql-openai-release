# Security / Безопасность

## Reporting a vulnerability

Please do not publish exploit details, credentials, private endpoints or confidential documents in a public issue.

If GitHub's private vulnerability reporting is enabled, use the repository's [Security tab](https://github.com/alexsis71/postgresql-openai-release/security) to report privately. If the private reporting option is unavailable, open a minimal [GitHub issue](https://github.com/alexsis71/postgresql-openai-release/issues) asking the maintainer for a private reporting channel, without including vulnerability details.

For a private report, include affected extension versions, the PostgreSQL version, a minimal reproduction with synthetic data, expected versus actual privileges or behaviour, and impact. Remove credentials and real document contents. No response-time commitment is currently declared.

## Operational guidance

- Review the [security model](docs/security_model.md) before deployment.
- Restrict outbound network access independently of database privileges.
- Use the minimum required role, document access and server permissions.
- Treat external model requests as disclosure to the configured endpoint and as side effects that cannot be rolled back.
- Treat extracted values as model output; type validation alone does not establish factual correctness.
- Consult [release notes](docs/release_notes.md) for fixes and the [migration guide](docs/migration_guide.md) before upgrades.

The documented validation baseline is PostgreSQL 17.12 with postgresql_openai 0.4.6 and ai_fdw 0.2.0. No broader security-support window is declared.

## По-русски

Не публикуйте подробности уязвимостей, ключи и реальные документы в открытых Issues. Используйте приватное сообщение об уязвимости в разделе Security, если оно доступно. Иначе создайте обращение с просьбой предоставить приватный канал, не раскрывая деталей. Укажите версии, минимальный пример на синтетических данных и последствия. Срок ответа не установлен.

См. [модель безопасности](docs/ru/security_model.md) и [руководство по миграции](docs/ru/migration_guide.md).
