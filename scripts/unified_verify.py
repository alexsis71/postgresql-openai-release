"""Verify a managed draft or existing object on the isolated semantic stand."""
import argparse
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys
import uuid

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts/verification"))

from alpha import execute_check, literal, qualified, Unsupported
from fixture import FixtureSession, docker, install_candidate, start_fixture_container
from screening import general_seal


def decode(data):
    return json.loads(data, parse_float=Decimal)


def encode(value):
    return json.dumps(value, ensure_ascii=False, default=str)


def text(value):
    return literal(value, "text")


def target(connection, draft, function, view):
    if draft is not None:
        query = f"""
SELECT json_build_object('draft', d.id, 'kind', d.object_kind, 'schema', d.target_schema,
    'name', d.object_name, 'ddl', d.ddl, 'binding', v.binding,
    'subject', ai._unified_subject(d.ddl, v.binding), 'pinned', d.skill_fingerprint,
    'decisions', d.skill_resolution->'decisions', 'ready', d.skill_resolution->>'status' = 'ready')
FROM ai.generation_draft d
CROSS JOIN LATERAL (SELECT ai._unified_policy(d.target_schema, d.object_name) binding) v
WHERE d.id = {draft} AND d.status = 'prepared';
"""
    elif function:
        query = f"""
BEGIN READ ONLY; SET LOCAL search_path=pg_catalog;
SELECT json_build_object('kind', 'function', 'schema', n.nspname, 'name', p.proname,
    'ddl', pg_get_functiondef(p.oid), 'binding', ai._unified_policy(n.nspname, p.proname))
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE p.oid=to_regprocedure({text(function)}) AND p.prokind='f';
ROLLBACK;
"""
    else:
        query = f"""
BEGIN READ ONLY; SET LOCAL search_path=pg_catalog;
SELECT json_build_object('kind', 'view', 'schema', n.nspname, 'name', c.relname,
    'ddl', format('CREATE VIEW %I.%I%s AS %s', n.nspname, c.relname,
        CASE WHEN c.reloptions @> ARRAY['security_invoker=true'] THEN ' WITH (security_invoker=true)' ELSE '' END,
        pg_get_viewdef(c.oid, false)),
    'binding', ai._unified_policy(n.nspname,c.relname))
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE c.oid=to_regclass({text(view)}) AND c.relkind='v';
ROLLBACK;
"""
    raw = connection(query)
    if not raw:
        raise ValueError("No matching prepared draft, ordinary function or view")
    obj = decode(raw)
    if obj["binding"] is None:
        raise ValueError("Target has no formal Skill binding")
    if draft is not None and (not obj["ready"] or obj["subject"] != obj["pinned"]):
        raise ValueError("Draft or Skill binding changed; prepare a new draft")
    return obj


def pinned_package(packages, obj):
    ref = obj["binding"]["verification"]
    package_name = ref["package"]
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", package_name):
        raise ValueError("Invalid verification package name")
    path = (packages / f"{package_name}.json").resolve()
    if not path.is_relative_to(packages.resolve()):
        raise ValueError("Verification package is outside the configured directory")
    raw = path.read_bytes()
    if sha256(raw).hexdigest() != ref["sha256"]:
        raise ValueError("Verification package SHA-256 mismatch")
    package = decode(raw)
    policy = obj["binding"]["policy"]
    if package["domain"] != policy["domain"] or package["scope"] != policy["scope"]:
        raise ValueError("Verification package does not cover the bound Skill scope")
    if package["kind"] != obj["kind"] or package["kind"] != policy["object_kind"]:
        raise ValueError("Verification object shape differs from the Skill")
    if obj.get("draft") is None:
        decisions = {f["decision"]: f["value"] for f in policy["facts"] if f["status"] == "confirmed"}
    else:
        decisions = obj["decisions"]
    if decisions != package["decisions"] or not set(policy["required"]) <= decisions.keys():
        raise ValueError("Verification package does not cover the effective decisions")
    if not {"P4b", "P6"} <= {probe["property"] for probe in package["checks"]}:
        raise ValueError("Independent value and structure checks are required")
    fixtures = []
    for fixture in package["fixtures"]:
        path = (ROOT / fixture["path"]).resolve()
        if not path.is_relative_to(ROOT) or sha256(path.read_bytes()).hexdigest() != fixture["sha256"]:
            raise ValueError("Verification fixture SHA-256 mismatch")
        fixtures.append(path.read_text(encoding="utf-8"))
    return package, "\n".join(fixtures)


def changed_catalog(connection, relations):
    changed = []
    for relation in relations:
        qualified(relation)
        schema, name = relation.split(".")
        same = connection(f"""
WITH captured AS (
    SELECT r.value FROM ai.catalog_snapshot s CROSS JOIN LATERAL
        jsonb_array_elements(s.metadata->'relations') r
    WHERE s.schema_name={text(schema)} AND r.value->>'name'={text(name)}
), live AS (
    SELECT r.value FROM jsonb_array_elements(ai._collect_catalog({text(schema)})->'relations') r
    WHERE r.value->>'name'={text(name)}
)
SELECT EXISTS(SELECT FROM captured JOIN live USING (value));
""")
        if same != "t":
            changed.append(relation)
    return changed


def sandbox_ddl(obj):
    original = obj["schema"] + "." + obj["name"]
    qualified(original)
    ddl = obj["ddl"].strip().removesuffix(";").strip()
    if "\\" in ddl:
        raise Unsupported("Backslashes are outside the isolated candidate DDL subset")
    kind = obj["kind"]
    prefix = rf"^CREATE(?:\s+OR\s+REPLACE)?\s+{kind}\s+{re.escape(original)}"
    if kind == "function":
        pattern = prefix + r"(?P<head>\([^;]*?\)\s+RETURNS\s+[^;]*?\bBEGIN\s+ATOMIC)\s*(?P<body>(?:SELECT|WITH)\b[^;]*);?\s*END$"
    else:
        pattern = prefix + r"(?P<head>(?:\s+WITH\s*\(\s*security_invoker\s*=\s*true\s*\))?\s+AS)\s+(?P<body>(?:SELECT|WITH)\b[^;]*)$"
    match = re.fullmatch(pattern, ddl, flags=re.IGNORECASE | re.DOTALL)
    if match is None:
        raise Unsupported("Expected one ordinary view or one parsed SQL-standard function")
    tail = "; END;" if kind == "function" else ";"
    return f"CREATE {kind.upper()} draft_author.{obj['name']}{match['head']} {match['body']}{tail}"


def compiled(package, probe, policy, identity):
    kind = package["kind"]
    shape = package["shape"]
    result = package["result"]
    measure = result[-1]["type"]
    prop = probe["property"]
    expected = probe["expected"]
    if shape == "scalar" and measure == "numeric" and expected is not None:
        expected = Decimal(str(expected))
    elif shape == "keyed_rows":
        expected = [[Decimal(str(value)) if value is not None and col["type"] == "numeric" else value
                     for value, col in zip(row, result, strict=True)] for row in expected]
    arguments = [dict(arg, value=value) for arg, value in zip(package["arguments"], probe["args"], strict=True)]
    contract = {"id": policy["scope"], "object_kind": kind, "shape": shape, "result_columns": result,
                "expected": expected, "arguments": arguments, "key": result[:-1]}
    declaration = {"measure": {"type": measure}, "properties": [prop]}
    if kind == "function":
        contract["object"] = identity + "(" + ",".join(a["type"] for a in arguments) + ")"
        declaration["period"] = {"type": package["period"], "start_inclusive": True, "end_inclusive": False}
    else:
        contract["object"] = identity
    contract.update(package.get("contract_options", {}))
    case = {"id": probe["id"], "object": identity, **probe.get("options", {})}
    return declaration, contract, package.get("source", {}), case, prop


def verify(obj, package, fixture):
    ddl = sandbox_ddl(obj)
    identity = "draft_author." + obj["name"]
    sandbox = "unified-check-" + uuid.uuid4().hex[:12]
    start_fixture_container(sandbox)
    sql = FixtureSession(sandbox)
    policy = obj["binding"]["policy"]
    checks = []
    try:
        sql("postgres", "CREATE ROLE golden_reader NOLOGIN;")
        install_candidate(sql, fixture, ddl)
        screen = general_seal(sql, "postgres", set(package["relations"]))
        types = [arg["type"] for arg in package["arguments"]]
        admission = screen(identity, types, object_kind=package["kind"])
        checks.append({"property": "P9", **admission})
        if package["kind"] == "function":
            facts = decode(sql("postgres", f"""
SELECT json_build_object('strict',p.proisstrict,'stable',p.provolatile='s',
    'invoker',NOT p.prosecdef,'no_guc',p.proconfig IS NULL,'parsed',p.prosqlbody IS NOT NULL)
FROM pg_proc p JOIN pg_namespace n ON p.pronamespace=n.oid
WHERE n.nspname='draft_author' AND p.proname={text(obj["name"])};
"""))
            attrs = policy["attributes"]
            demanded = {"no_guc", "parsed"}
            demanded.update(name for attr, name in (("null_input","strict"),("volatility","stable"),("security","invoker"))
                            if attr in attrs)
            checks.append({"property": "attributes", "status": "PASS" if all(facts.get(k) for k in demanded) else "FAIL",
                           "observed": facts, "required": sorted(demanded)})
        if admission["status"] == "PASS":
            for probe in package["checks"]:
                check = execute_check(sql, *compiled(package, probe, policy, identity), database="postgres",
                                      reader="golden_reader", screen=screen)
                check["expected"] = probe["expected"]
                checks.append(check)
    finally:
        try:
            sql.close()
        finally:
            docker("stop", "-t", "2", sandbox, check=False)
    if docker("container", "inspect", sandbox, check=False).returncode == 0:
        raise RuntimeError("Independent sandbox teardown failed")
    statuses = {check["status"] for check in checks}
    return next(s for s in ("ERROR", "UNSUPPORTED", "FAIL", "INCONCLUSIVE", "PASS") if s in statuses), checks


def main(container, database, user, packages, draft, function, view):
    def connection(query):
        result = subprocess.run(
            ["docker", "exec", "-i", container, "psql", "-XqAt", "-U", user, "-d", database,
             "-v", "ON_ERROR_STOP=1"], input=query.encode("utf-8"),
            capture_output=True, timeout=30,
        )
        if result.returncode:
            raise RuntimeError(result.stderr.decode("utf-8", errors="replace").strip())
        return result.stdout.decode("utf-8").strip()

    obj = target(connection, draft, function, view)
    try:
        package, fixture = pinned_package(packages, obj)
        drift = changed_catalog(connection, package["relations"])
        if drift:
            verdict, checks = "INCONCLUSIVE", [{"status": "INCONCLUSIVE", "property": "catalog",
                "detail": "Catalog differs from the configured snapshot", "relations": drift}]
        else:
            verdict, checks = verify(obj, package, fixture)
    except Unsupported as exc:
        verdict, checks = "UNSUPPORTED", [{"status": "UNSUPPORTED", "detail": str(exc)}]
    except (RuntimeError, ValueError, KeyError, OSError) as exc:
        verdict, checks = "ERROR", [{"status": "ERROR", "detail": str(exc)}]
    if draft is not None:
        connection(f"""
INSERT INTO ai.skill_verification(draft_id,subject_sha256,verdict,checks)
VALUES ({draft}, {text(obj['subject'])}, {text(verdict)}, {text(encode(checks))}::jsonb)
ON CONFLICT (draft_id) DO UPDATE SET subject_sha256=excluded.subject_sha256,
    verdict=excluded.verdict, checks=excluded.checks, checked_at=clock_timestamp();
""")
    print(encode({"target": f"{obj['schema']}.{obj['name']}", "skill": obj["binding"]["ref"],
                  "verdict": verdict, "checks": checks, "draft": draft}))
    return 0 if verdict == "PASS" else 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--container", required=True, help="Local development PostgreSQL container")
    parser.add_argument("--database", default="postgres")
    parser.add_argument("--user", default="postgres")
    parser.add_argument("--packages", type=Path, default=ROOT / "examples/unified_skills/checks")
    subject = parser.add_mutually_exclusive_group(required=True)
    subject.add_argument("--draft", type=int)
    subject.add_argument("--function")
    subject.add_argument("--view")
    try:
        sys.exit(main(**vars(parser.parse_args())))
    except (RuntimeError, ValueError, KeyError, OSError) as exc:
        parser.exit(2, f"{exc}\n")
