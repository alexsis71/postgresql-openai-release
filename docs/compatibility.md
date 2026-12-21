# PostgreSQL compatibility

[По-русски](ru/compatibility.md)
The [0.4.9 CI run](https://github.com/alexsis71/postgresql-openai-release/actions/runs/50780427042) built the extension and tested Structured Query against a mock API on Linux with these Docker images. The checks cover SQL, foreign tables, HTTP request counts and access boundaries.

| PostgreSQL | Docker | CI |
|---|---|---|
| 17 | `postgres:17-trixie` | PASS |
| 18 | `postgres:18.7-trixie` | PASS |
| 19 | `postgres:19.0-trixie` | PASS |

[Release assets](https://github.com/alexsis71/postgresql-openai-release/releases/tag/v0.4.9) support fresh installations only. The SQL ZIP omits the native library. The Docker archive contains build files. These checks do not establish native Windows or macOS support or assess a real model.


## Docker and CI

The [source Dockerfile](../Dockerfile) defaults to `postgres:17-trixie`. Specify `--build-arg POSTGRES_IMAGE=postgres:18.7-trixie` or `POSTGRES_IMAGE=postgres:19.0-trixie` to build against that server. Use the same major version for PostgreSQL, PGXS, pgsql-http and `ai_fdw.so`. On PostgreSQL 18 and later, mount a volume at `/var/lib/postgresql` using the official image's major-specific data directory layout.

The [GitHub Actions workflow](../.github/workflows/compatibility.yml) pins an image for each major, builds the C library separately, creates a disposable cluster and runs the [counting mock checks](../examples/structured_query/check_mock.py). Run them locally with `python3 -B examples/structured_query/check_mock.py IMAGE` after building the release image. Each PostgreSQL job must pass before publishing a release that claims support for that platform. Model quality and native operating systems outside the table require separate evidence.
