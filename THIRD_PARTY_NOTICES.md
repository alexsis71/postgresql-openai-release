# Third-party dependencies

The [PostgreSQL License in this repository](LICENSE) covers the project materials. Dependencies carry their own licenses and copyright notices.

| Dependency | Use | License |
|---|---|---|
| PostgreSQL | Server, build headers and PGXS | [PostgreSQL License](https://www.postgresql.org/about/licence/) |
| pgsql-http | Compatibility extension installed from a PostgreSQL package repository | [MIT](https://github.com/pramsey/pgsql-http/blob/v1.7.2/LICENSE.md) |
| libcurl | Shared library used by `ai_fdw.so` | [curl license](https://curl.se/docs/copyright.html) |
| OpenSSL | TLS library used by the Debian libcurl build | [OpenSSL license information](https://openssl-library.org/source/license/) |
| Python | Runtime for the Structured Query test client and mock API | [Python license information](https://docs.python.org/3/license.html) |

Debian-based Docker builds also include the software in the [official PostgreSQL image](https://github.com/docker-library/docs/blob/master/postgres/README.md#license) and packages installed by the Dockerfile. For a redistributed image or binary package, retain applicable notices and check the obligations for the exact contents of that artifact.
