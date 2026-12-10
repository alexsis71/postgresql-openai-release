# Contributing / Участие в проекте

This public release repository welcomes technical feedback, reproducible bug reports, documentation corrections and proposals for practical use cases.

## Report an issue

Use [GitHub Issues](https://github.com/alexsis71/postgresql-openai-release/issues) for reproducible bugs and concrete tasks. Use [Discussions](https://github.com/alexsis71/postgresql-openai-release/discussions) for questions, ideas and examples. Before posting, search existing issues and check the [developer guide](docs/developer_guide.md), [security model](docs/security_model.md) and [known limitations](README.md#known-limitations).

Include:

- PostgreSQL version, operating system or Docker setup, extension versions and installation/upgrade path;
- a minimal SQL reproduction using synthetic data, expected and actual results, and SQLSTATE where available;
- provider/API type and model identifier when relevant, without credentials or private endpoint details;
- for FDW behaviour, the execution plan and measured API call counts if available (EXPLAIN ANALYZE executes the query and may contact the model).

Do not submit secrets, confidential documents, full prompts containing sensitive data, or production dumps. For vulnerabilities, follow [SECURITY.md](SECURITY.md).

## Propose a change

Discuss significant interface, transport or architecture changes in an issue before implementation. For documentation suggestions, include the affected path and proposed correction. Keep English and Russian documentation consistent, preserve native PostgreSQL semantics, and distinguish structural validation from factual accuracy.

For future releases, update the version references in both public READMEs in place. Package-specific instructions belong in the archive and must not overwrite the public introduction or diagram. Check both READMEs and run the [compatibility workflow](.github/workflows/compatibility.yml) before publishing.

Contribute under the [PostgreSQL License](LICENSE) and confirm you have the right to submit your changes under those terms. Identify any reused material and its license. Include the project license and applicable [third-party notices](THIRD_PARTY_NOTICES.md) in new release packages. Include only materials whose redistribution terms are documented.

## По-русски

Приветствуются воспроизводимые сообщения об ошибках, поправки документации и сценарии применения. Указывайте версии, минимальный SQL-пример на синтетических данных, ожидаемый и фактический результат, при необходимости SQLSTATE и фактическое число обращений к API. Не публикуйте секреты и конфиденциальные данные. Существенные изменения предварительно обсуждайте в Issues; условия передачи кода уточняйте у владельца.
