# syntax=docker/dockerfile:1
ARG POSTGRES_IMAGE=postgres:17-trixie

FROM ${POSTGRES_IMAGE} AS builder
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential libcurl4-openssl-dev postgresql-server-dev-${PG_MAJOR} \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build
COPY c/ ./c/
COPY extension/ ./extension/
RUN make -C c PG_CONFIG=/usr/lib/postgresql/${PG_MAJOR}/bin/pg_config \
    && make -C c PG_CONFIG=/usr/lib/postgresql/${PG_MAJOR}/bin/pg_config DESTDIR=/stage install \
    && install -d /stage/usr/share/postgresql/${PG_MAJOR}/extension \
    && install -m 0644 extension/*.control extension/*.sql /stage/usr/share/postgresql/${PG_MAJOR}/extension/

FROM ${POSTGRES_IMAGE}
RUN apt-get update \
    && apt-get install -y --no-install-recommends libcurl4t64 postgresql-${PG_MAJOR}-http \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /stage/ /
COPY LICENSE THIRD_PARTY_NOTICES.md /usr/share/doc/postgresql-openai/
COPY <<'SQL' /docker-entrypoint-initdb.d/10-postgresql-openai.sql
CREATE EXTENSION IF NOT EXISTS ai_fdw CASCADE;
CREATE EXTENSION IF NOT EXISTS postgresql_openai;
SQL
