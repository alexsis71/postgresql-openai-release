# PostgreSQL compatibility

[По-русски](ru/compatibility.md)

The source checkout builds and installs postgresql_openai **0.4.6** and ai_fdw **0.2.0** with the corresponding server headers. These observations apply to Debian 13 on Linux x86-64.

| PostgreSQL | Server package | Native source installation | Published v0.4.6 assets |
|---|---|---|---|
| 17.12 | `17.12-1.pgdg13+1` | Built and installed | Docker build context for 17 and SQL upgrade bundle |
| 18.7 | `18.7-1.pgdg13+5` | Built and installed | No PostgreSQL 18 binary bundle |
| 19.0 | `19.0-2.pgdg13+1` | Built and installed | No PostgreSQL 19 binary bundle |

PostgreSQL 19.0 is a stable upstream release. Builds on 18 and 19 require the compatibility changes in this checkout. The table covers the versions and platform listed. See the [PostgreSQL 19.0 release notes](https://www.postgresql.org/docs/release/19.0/) and [published extension assets](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.6).

## Docker and CI

The [source Dockerfile](../Dockerfile) defaults to `postgres:17-trixie`. Specify `--build-arg POSTGRES_IMAGE=postgres:18.7-trixie` or `POSTGRES_IMAGE=postgres:19.0-trixie` to build against that server. Use the same major version for PostgreSQL, PGXS, pgsql-http and `ai_fdw.so`. On PostgreSQL 18 and later, mount a volume at `/var/lib/postgresql` using the official image's major-specific data directory layout.

The [GitHub Actions workflow](../.github/workflows/compatibility.yml) pins an image for each major, builds the C library separately, creates a disposable cluster and runs the [counting mock checks](../examples/structured_query/check_mock.py). Run them locally with `python3 -B examples/structured_query/check_mock.py IMAGE` after building the release image. Each PostgreSQL job must pass before publishing a release that claims support for that platform. Model quality and native operating systems outside the table require separate evidence.
