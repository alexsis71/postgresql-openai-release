"""Exercise a freshly built release image against an isolated counting API."""
import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess
import time
import uuid


ROOT = Path(__file__).resolve().parent
DATABASE = "structured_query_demo"
TOTALS = "Aluminum|kg|80\nCopper|kg|35\nSheet steel|kg|170"
GROUP = "SELECT material, unit, sum(quantity) FROM ai.invoice_items GROUP BY 1,2 ORDER BY 1;"
CURSOR = "SELECT ai.llm_query_cursor('Extract line items', ARRAY[201,202]::bigint[], 'invoice_demo');"
TYPED = """SELECT * FROM ai.llm_query('Extract line items', ARRAY[201,202]::bigint[], 'invoice_demo',
    '[{"name":"document_id","type":"bigint"},{"name":"material","type":"text"},
      {"name":"quantity","type":"numeric"},{"name":"unit","type":"text"}]')
    AS t(document_id bigint, material text, quantity numeric, unit text);"""
JOIN = "SELECT a.material FROM ai.invoice_items a JOIN ai.invoice_items b ON a.material=b.material;"
CTE = """WITH extracted AS MATERIALIZED (SELECT * FROM ai.invoice_items)
    SELECT a.material FROM extracted a JOIN extracted b ON a.material=b.material;"""
POST = "/v1/chat/completions"


def docker(*args, check=True, data=None):
    return subprocess.run(["docker", *args], input=data, capture_output=True,
                          encoding="utf-8", check=check, timeout=120)


def wait_for(probe, container):
    for _ in range(60):
        if probe().returncode == 0:
            return
        time.sleep(1)
    log = docker("logs", container, check=False)
    raise RuntimeError(f"{container} did not become ready: {log.stdout}\n{log.stderr}")


def require(condition, detail):
    if not condition:
        raise RuntimeError(detail)


def run(image, mock_image):
    suffix = uuid.uuid4().hex[:12]
    network, db, mock = (prefix + suffix for prefix in ("invoice-net-", "invoice-db-", "invoice-api-"))
    docker("network", "create", "--internal", network)
    try:
        docker("create", "--name", mock, "--network", network, "--network-alias", "mock",
               "--entrypoint", "python3", mock_image, "/tmp/mock_api.py")
        docker("cp", str(ROOT / "mock_api.py"), f"{mock}:/tmp/mock_api.py")
        docker("start", mock)
        docker("run", "-d", "--name", db, "--network", network, "-e", "POSTGRES_HOST_AUTH_METHOD=trust",
               "-e", f"POSTGRES_DB={DATABASE}", image)
        docker("cp", str(ROOT), f"{db}:/demo")
        psql = ("exec", "-i", db, "psql", "-XAt", "-U", "postgres", "-d", DATABASE,
                "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose")
        http_counts = ("exec", mock, "python3", "-c",
                       "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:8765/counts').read().decode())")
        wait_for(lambda: docker(*http_counts, check=False), mock)
        wait_for(lambda: docker("exec", db, "pg_isready", "-h", "127.0.0.1", check=False), db)

        def counts():
            return Counter(json.loads(docker(*http_counts).stdout))

        def measured(name, sql=None, args=(), expected=None, state=None, requests=None):
            before = counts()
            result = docker(*psql, *args, data=sql, check=False)
            actual = counts() - before
            require(actual == (requests or {}), f"{name}: HTTP {dict(actual)}")
            if state is None:
                require(result.returncode == 0, f"{name}: {result.stderr}")
            else:
                require(result.returncode != 0 and state + ":" in result.stderr, f"{name}: {result.stderr}")
            if expected is not None:
                require(expected in result.stdout, f"{name}: {result.stdout}")
            print(f"{name}: PASS HTTP {dict(actual)}", flush=True)

        setup = ("-v", "model_base_url=http://mock:8765/v1", "-v", "model_id=invoice-mock",
                 "-f", "/demo/setup.sql")
        measured("extensions", "SELECT current_setting('server_version_num');"
                 "SELECT string_agg(extname||'='||extversion, ',' ORDER BY extname) FROM pg_extension "
                 "WHERE extname IN ('ai_fdw','postgresql_openai');",
                 expected="ai_fdw=0.2.0,postgresql_openai=0.4.6")
        print(docker(*psql, data="SELECT version();").stdout.strip(), flush=True)
        measured("setup", args=setup)
        measured("setup refuses collision", args=setup, state="P0001")
        measured("first answer", "SELECT answer FROM ai.llm('Reply briefly.', '2 + 2?', 'invoice_demo');",
                 expected="4", requests={POST: 1})
        measured("cursor and FETCH", args=("-f", "/demo/cursor_demo.sql"),
                 expected="201|001|2026-12-01", requests={POST: 2})
        measured("typed SELECT and JOIN", args=("-f", "/demo/typed_query_demo.sql"),
                 expected="Sheet steel|Ferrous|kg|170", requests={POST: 2})
        measured("FDW totals", GROUP, expected=TOTALS, requests={POST: 1})
        measured("Skills", "SELECT DISTINCT skill_id, skill_version FROM ai.llm_query_run ORDER BY 1;",
                 expected="invoice-header|1\ninvoice-items|1")
        measured("direct self-join", "EXPLAIN (ANALYZE, VERBOSE) " + JOIN, requests={POST: 2})
        measured("materialized self-join", "EXPLAIN (ANALYZE, VERBOSE) " + CTE, requests={POST: 1})
        for name, query in {"cursor": CURSOR, "typed": TYPED, "FDW": GROUP,
                            "EXPLAIN ANALYZE": "EXPLAIN ANALYZE " + GROUP}.items():
            measured("READ ONLY " + name, "BEGIN READ ONLY;\n" + query, state="25006")
        measured("READ ONLY plain EXPLAIN", "BEGIN READ ONLY; EXPLAIN " + GROUP + " ROLLBACK;")
        measured("READ ONLY ai.llm", "BEGIN READ ONLY; SELECT answer FROM "
                 "ai.llm('Reply briefly.', '2 + 2?', 'invoice_demo'); ROLLBACK;", requests={POST: 1})
        measured("alternate declared server", """
            CREATE SERVER route_check FOREIGN DATA WRAPPER ai_fdw OPTIONS (base_url 'http://mock:8765/second/v1');
            CREATE USER MAPPING FOR CURRENT_USER SERVER route_check;
            CREATE FOREIGN TABLE invoice_demo.routed(document_id bigint, material text, quantity numeric, unit text)
            SERVER route_check OPTIONS (resource 'structured_query', source 'invoice_demo_en',
                profile 'invoice_demo', skill 'invoice-items@1');
            SELECT count(*) FROM invoice_demo.routed;
            DROP FOREIGN TABLE invoice_demo.routed;
            DROP USER MAPPING FOR CURRENT_USER SERVER route_check;
            DROP SERVER route_check;
            """, expected="4", requests={"/second" + POST: 1})
        measured("access fixtures", """
            CREATE ROLE invoice_probe NOLOGIN;
            GRANT USAGE ON FOREIGN SERVER invoice_demo_api TO invoice_probe;
            CREATE USER MAPPING FOR invoice_probe SERVER invoice_demo_api
                OPTIONS (secret_ref 'invoice_mock_missing');
            """)
        measured("document access denied", "SET ROLE invoice_probe;\n" + CURSOR, state="42501")
        measured("document access setup", "UPDATE ai.structured_document SET reader_oid='invoice_probe'::regrole "
                 "WHERE id IN (201,202);")
        measured("invalid authorization", "SET ROLE invoice_probe;\n" + CURSOR, state="42501")
        measured("column access denied", "BEGIN; REVOKE SELECT ON ai.structured_document FROM PUBLIC; "
                 "GRANT SELECT (id, content) ON ai.structured_document TO invoice_probe; "
                 "SET ROLE invoice_probe;\n" + CURSOR, state="42501")
        measured("remove access fixtures", "DROP USER MAPPING FOR invoice_probe SERVER invoice_demo_api; "
                 "REVOKE USAGE ON FOREIGN SERVER invoice_demo_api FROM invoice_probe; DROP ROLE invoice_probe; "
                 "CREATE TABLE public.cleanup_sentinel(id int); INSERT INTO public.cleanup_sentinel VALUES (73);")
        measured("cleanup", args=("-f", "/demo/cleanup.sql"))
        measured("unrelated data survives", "TABLE public.cleanup_sentinel;", expected="73")
        measured("repeat setup", args=setup)
    finally:
        docker("rm", "-fv", db, mock, check=False)
        docker("network", "rm", network, check=False)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", help="Built release Docker image")
    parser.add_argument("--mock-image", default="python:3.12-alpine", help="Image with python3 available")
    args = parser.parse_args()
    run(args.image, args.mock_image)
