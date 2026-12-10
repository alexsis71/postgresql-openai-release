"""Container and psql support for the independent verifier."""
import subprocess
import tempfile
import time
import uuid

from alpha import identifier
from screening import general_seal

IMAGE = 'postgres@sha256:a77aa70e641402a21411b92b721c58d10f23b50ae5fdd2333efd22d166e1e5f7'


def docker(*args, data=None, check=True):
    result = subprocess.run(('docker', *args), input=data, capture_output=True)
    if check and result.returncode:
        raise RuntimeError(f'{args}: {result.stderr.decode(errors="replace")}')
    return result


class FixtureSession:
    """One psql connection to an isolated fixture database."""

    def __init__(self, container):
        self.container = container
        self.process = None
        self.errors = tempfile.TemporaryFile()

    def __call__(self, db, statement):
        if db != "postgres":
            raise ValueError("Fixture session is pinned to postgres")
        if self.process is None:
            self.start()
        tag = uuid.uuid4().hex.encode("ascii")
        command = statement.rstrip().encode("utf-8") + b"\n;\nRESET ALL;\n\\echo " + tag + b"\n"
        self.process.stdin.write(command)
        self.process.stdin.flush()
        output = []
        for line in self.process.stdout:
            if line.rstrip() == tag:
                return b"".join(output)
            output.append(line)
        self.close_process()
        self.errors.seek(0)
        reason = self.errors.read().decode("utf-8", errors="replace")
        raise RuntimeError(reason.strip() or "Fixture psql session closed before completing the command")

    def start(self):
        self.errors.seek(0)
        self.errors.truncate()
        self.process = subprocess.Popen(
            ("docker", "exec", "-i", "-e", "PGOPTIONS=-c client_min_messages=warning", self.container,
             "psql", "-XqAt", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1"),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.errors,
        )

    def close_process(self):
        if self.process is not None:
            self.process.stdin.close()
            self.process.stdout.close()
            self.process.wait(timeout=15)
            self.process = None

    def close(self):
        self.close_process()
        self.errors.close()


def start_fixture_container(container):
    docker("run", "-d", "--rm", "--network", "none", "--pull", "never", "--name", container,
           "-e", "POSTGRES_HOST_AUTH_METHOD=trust", IMAGE, "-c", "listen_addresses=",
           "-c", "statement_timeout=10000")
    for _ in range(80):
        ready = docker("exec", container, "sh", "-c",
                       'test "$(cat /proc/1/comm)" = postgres && pg_isready -q', check=False)
        if not ready.returncode:
            return
        time.sleep(0.5)
    docker("stop", "-t", "2", container, check=False)
    raise RuntimeError("PostgreSQL startup timeout")


def install_candidate(sql, fixture, candidate):
    setup = "DROP SCHEMA IF EXISTS draft_author, material, service CASCADE;\n"
    sql("postgres", setup + "CREATE SCHEMA draft_author;\n" + fixture + "\n" + candidate)
    schemas = sql("postgres", "SELECT nspname FROM pg_namespace "
                  "WHERE nspname IN ('draft_author','material','service');").decode().splitlines()
    for schema in schemas:
        name = identifier(schema)
        sql("postgres", f"GRANT USAGE ON SCHEMA {name} TO golden_reader; "
            f"GRANT SELECT ON ALL TABLES IN SCHEMA {name} TO golden_reader; "
            f"GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA {name} TO golden_reader;")
    relations = set(sql("postgres", "SELECT schemaname||'.'||tablename FROM pg_tables "
                        "WHERE schemaname IN ('material','service');").decode().splitlines())
    return general_seal(sql, "postgres", relations)
