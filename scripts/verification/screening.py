"""Fail-closed P9 admission for the sealed, reviewed SQL benchmark fixtures."""
import json
from pathlib import Path
import re

from alpha import LITERAL_TYPES, RESULT_TYPES, checksum, literal, qualified

PRIMITIVE_ALLOWLIST = Path(__file__).resolve().parent / 'manifests/p9_primitives_v1.json'


def signature(object_name, types):
    qualified(object_name)
    if any(kind not in LITERAL_TYPES for kind in types):
        raise ValueError('Unsupported signature types')
    return f"{object_name}({','.join(types)})"





SUPPORTED_COLUMN_TYPES = ','.join(literal(kind, 'text') for kind in sorted(LITERAL_TYPES))
_NODE_TOKEN = re.compile(r'\s*(?:("(?:[^"\\]|\\.)*")|([{}():\[\]])|(<>)|((?:\\.|[^\s{}():\[\]])+))')


def parse_node_tree(text):
    """Parse a PostgreSQL pg_node_tree text into nested dicts/lists (stdlib only)."""
    tokens = []
    pos = 0
    while pos < len(text):
        match = _NODE_TOKEN.match(text, pos)
        if not match:
            if text[pos:].strip() == '':
                break
            raise ValueError(f'Unparseable node tree at {pos}: {text[pos:pos+40]!r}')
        pos = match.end()
        quoted, punct, empty, atom = match.groups()
        if quoted is not None:
            tokens.append(('str', json.loads(quoted)))
        elif punct is not None:
            tokens.append((punct, punct))
        elif empty is not None:
            tokens.append(('empty', None))
        else:
            tokens.append(('atom', atom))
    index = 0

    def peek():
        return tokens[index] if index < len(tokens) else (None, None)

    def value():
        nonlocal index
        kind, val = peek()
        if kind == '{':
            index += 1
            node = {'_node': tokens[index][1]}
            index += 1
            while peek()[0] == ':':
                index += 1
                field = tokens[index][1]
                index += 1
                item = value()
                if peek()[0] == '[':
                    item = [item, value()]
                node[field] = item
            if peek()[0] != '}':
                raise ValueError(f'Malformed node {node.get("_node")}')
            index += 1
            return node
        if kind in ('(', '['):
            closer = ')' if kind == '(' else ']'
            index += 1
            items = []
            while peek()[0] != closer:
                items.append(value())
            index += 1
            return items
        if kind == 'str':
            index += 1
            return val
        if kind == 'empty':
            index += 1
            return None
        if kind == 'atom':
            index += 1
            if val in ('true', 'false'):
                return val == 'true'
            if re.fullmatch(r'-?\d+', val):
                return int(val)
            return val
        raise ValueError(f'Unexpected node-tree token {peek()}')

    return value()


def _walk(node):
    if isinstance(node, dict):
        yield node
        for item in node.values():
            yield from _walk(item)
    elif isinstance(node, list):
        for item in node:
            yield from _walk(item)


def body_facts(tree):
    """Extract structural facts and forbidden forms from a parsed SQL body."""
    func_oids, agg_oids, op_oids, rel_oids = set(), set(), set(), set()
    commands, reasons = set(), set()
    for node in _walk(tree):
        kind = node.get('_node')
        if kind == 'FUNCEXPR':
            func_oids.add(node.get('funcid'))
        elif kind == 'AGGREF':
            agg_oids.add(node.get('aggfnoid'))
        elif kind == 'OPEXPR':
            op_oids.add(node.get('opfuncid'))
        elif kind == 'WINDOWFUNC':
            reasons.add('unsupported_aggregation: window function')
        elif kind == 'RANGETBLENTRY' and node.get('rtekind') == 0:
            rel_oids.add(node.get('relid'))
        elif kind == 'QUERY':
            commands.add(node.get('commandType'))
            if node.get('utilityStmt') is not None:
                reasons.add('unsupported_statement: utility statement in body')
            if node.get('resultRelation') not in (0, None):
                reasons.add('unsupported_statement: modifying statement in body')
            if node.get('hasWindowFuncs'):
                reasons.add('unsupported_aggregation: window function')
            if node.get('hasDistinctOn'):
                reasons.add('unsupported_aggregation: DISTINCT ON')
            if node.get('hasModifyingCTE'):
                reasons.add('unsupported_statement: modifying CTE')
            if node.get('hasForUpdate'):
                reasons.add('unsupported_statement: FOR UPDATE locking')
            if node.get('hasRecursive'):
                reasons.add('unsupported_statement: recursive CTE')
    if not commands:
        reasons.add('unsupported_shape: empty SQL body')
    elif commands != {1}:
        reasons.add('unsupported_statement: non-SELECT command in body')
    return {
        'function_oids': sorted(o for o in func_oids | op_oids if o),
        'aggregate_oids': sorted(o for o in agg_oids if o),
        'relation_oids': sorted(o for o in rel_oids if o),
        'reasons': sorted(reasons),
    }


GENERAL_CATALOG = """
SELECT coalesce(json_object_agg(p.oid::text, json_build_object(
    'name', p.oid::regprocedure::text, 'schema', n.nspname,
    'kind', p.prokind, 'language', l.lanname, 'parsed', p.prosqlbody IS NOT NULL,
    'security_definer', p.prosecdef, 'volatility', p.provolatile, 'configuration', p.proconfig,
    'returns_set', p.proretset, 'return_type', format_type(p.prorettype,NULL),
    'argument_types', ARRAY(SELECT format_type(t,NULL) FROM unnest(p.proargtypes) t),
    'output_types', ARRAY(SELECT format_type(a.argtype,NULL)
        FROM unnest(p.proallargtypes,p.proargmodes) a(argtype,mode) WHERE a.mode IN ('o','t','b')),
    'definition_sha256', encode(sha256(convert_to(pg_get_functiondef(p.oid),'UTF8')),'hex'),
    'body', p.prosqlbody::text
) ORDER BY p.oid::text), '{}'::json)
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace JOIN pg_language l ON l.oid=p.prolang
WHERE n.nspname NOT IN ('pg_catalog','information_schema')
  AND n.nspname NOT LIKE 'pg_toast%' AND n.nspname NOT LIKE 'pg_temp%' AND n.nspname NOT LIKE 'pg_toast_temp%';
"""

RELATION_MAP = """
SELECT coalesce(json_object_agg(c.oid::text, json_build_object(
    'name', c.oid::regclass::text, 'relkind', c.relkind) ORDER BY c.oid::text), '{}'::json)
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%'
  AND c.relkind IN ('r','v','m','p','f');
"""

VIEW_BODIES = """
SELECT coalesce(json_object_agg(c.oid::text, r.ev_action::text ORDER BY c.oid::text), '{}'::json)
FROM pg_class c JOIN pg_rewrite r ON r.ev_class=c.oid JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE c.relkind='v' AND r.rulename='_RETURN' AND n.nspname NOT IN ('pg_catalog','information_schema');
"""


def general_seal(sql, database, relations, *, reviewed_legacy=None):
    """Structural admission for new supported-class objects.

    A candidate is admitted when its parsed SQL body is SELECT-only within the supported
    class and its transitive closure reduces to reviewed built-in primitives, allowed base
    relations and recursively admitted user functions/views. Legacy string bodies have no
    parsed body to verify and are admitted only through the explicit reviewed contour.
    """
    manifest = json.loads(PRIMITIVE_ALLOWLIST.read_bytes())
    if manifest['version'] != 1:
        raise RuntimeError('Unsupported primitive allowlist version')
    allowlist = manifest['primitives']
    primitive_values = ', '.join(literal(name, 'text') for name in sorted(allowlist))
    primitive_oids = {int(oid): sig for oid, sig in json.loads(sql(database,
        'SET search_path = pg_catalog; '
        f"SELECT coalesce(json_object_agg(p.oid::text, p.oid::regprocedure::text ORDER BY p.oid::text),'{{}}'::json) "
        f"FROM pg_proc p WHERE p.pronamespace='pg_catalog'::regnamespace "
        f'AND p.oid::regprocedure::text IN ({primitive_values});')).items()}
    aggregate_names = {int(oid): sig for oid, sig in json.loads(sql(database,
        'SET search_path = pg_catalog; '
        "SELECT coalesce(json_object_agg(p.oid::text, p.oid::regprocedure::text ORDER BY p.oid::text),'{}'::json) "
        "FROM pg_proc p WHERE p.prokind='a';")).items()}
    catalog = json.loads(sql(database, 'BEGIN READ ONLY; SET LOCAL search_path = pg_catalog; '
                             + GENERAL_CATALOG + ' ROLLBACK;'))
    routines = {facts['name']: dict(facts, oid=int(oid)) for oid, facts in catalog.items()}
    routines_by_oid = {facts['oid']: name for name, facts in routines.items()}
    relation_map = {int(oid): info for oid, info in json.loads(sql(database,
        'SET search_path = pg_catalog; ' + RELATION_MAP)).items()}
    view_bodies = {int(oid): body for oid, body in json.loads(sql(database,
        'SET search_path = pg_catalog; ' + VIEW_BODIES)).items()}
    view_fingerprints = {relid: checksum(body.encode()) for relid, body in view_bodies.items()}
    relation_values = ', '.join(literal(name, 'text') for name in sorted(relations))
    relation_facts = json.loads(sql(database, f"""
        SET search_path = pg_catalog;
        SELECT coalesce(json_object_agg(c.oid::regclass::text,
            c.relkind = 'r' AND NOT c.relrowsecurity AND NOT c.relhasrules
            AND NOT c.relispartition AND NOT EXISTS (
                SELECT 1 FROM pg_inherits WHERE inhparent=c.oid OR inhrelid=c.oid
            ) AND NOT EXISTS (
                SELECT 1 FROM pg_attribute a WHERE a.attrelid=c.oid
                  AND a.attnum>0 AND NOT a.attisdropped
                  AND format_type(a.atttypid,NULL) NOT IN ({SUPPORTED_COLUMN_TYPES})
            )), '{{}}'::json)
        FROM pg_class c
        WHERE c.oid::regclass::text IN ({relation_values});
    """))
    if relation_facts != dict.fromkeys(relations, True):
        raise RuntimeError(f'Pinned base relations are missing or unsupported: {relation_facts}')
    legacy = reviewed_legacy or {}

    def current_definition_hash(name):
        return sql(database, 'SET search_path = pg_catalog; '
                   'SELECT encode(sha256(convert_to(pg_get_functiondef(p.oid),\'UTF8\')),\'hex\') '
                   f'FROM pg_proc p WHERE p.oid::regprocedure::text = {literal(name,"text")};').decode().strip()

    def current_view_hash(relid, name):
        result = sql(database, 'SET search_path = pg_catalog; '
                     "SELECT encode(sha256(convert_to(r.ev_action::text,'UTF8')),'hex') "
                     f"FROM pg_rewrite r JOIN pg_class c ON c.oid=r.ev_class "
                     f"WHERE c.oid={int(relid)} AND c.relkind='v' AND r.rulename='_RETURN' "
                     f"AND c.oid=to_regclass({literal(name,'text')});").decode().strip()
        return result or None

    def check(object_name, argument_types, *, object_kind='function'):
        qualified(object_name)
        if object_kind == 'view' and not argument_types:
            root = object_name
        elif object_kind == 'function':
            root = signature(object_name, argument_types)
        else:
            raise ValueError('Unsupported candidate object kind or arguments')
        seen, seen_views, edges = {}, set(), []

        def process_dependencies(facts, owner, stack):
            for oid in facts['aggregate_oids']:
                if oid in primitive_oids:
                    edges.append({'from': owner, 'to': primitive_oids[oid], 'kind': 'primitive'})
                else:
                    return f'unsupported_aggregation: {aggregate_names.get(oid, f"oid {oid}")} in {owner}'
            for oid in facts['function_oids']:
                if oid in primitive_oids:
                    edges.append({'from': owner, 'to': primitive_oids[oid], 'kind': 'primitive'})
                    continue
                target = routines_by_oid.get(oid)
                if target is None:
                    return f'unsupported_call_chain: unresolved function oid {oid} in {owner}'
                edges.append({'from': owner, 'to': target, 'kind': 'routine'})
                reason = visit_routine(target, (*stack, owner))
                if reason:
                    return reason
            for relid in facts['relation_oids']:
                info = relation_map.get(relid)
                if info is None:
                    return f'unresolved_or_unsupported_dependency: relation oid {relid} in {owner}'
                name = info['name']
                edges.append({'from': owner, 'to': name, 'kind': 'relation'})
                if info['relkind'] == 'r':
                    if name not in relations or relation_facts.get(name) is not True:
                        return f'unresolved_or_unsupported_dependency: {name}'
                elif info['relkind'] == 'v':
                    reason = visit_view(relid, name, (*stack, owner))
                    if reason:
                        return reason
                else:
                    return f'unsupported_shape: relation kind {info["relkind"]} for {name}'
            return None

        def visit_view(relid, name, stack):
            if name in stack:
                return f'unsupported_call_chain: cyclic view {name}'
            if relid in seen_views:
                return None
            body = view_bodies.get(relid)
            if body is None:
                return f'unresolved_or_unsupported_dependency: view body {name}'
            current = current_view_hash(relid, name)
            if current is None or current != view_fingerprints.get(relid):
                return f'definition_changed_after_seal: view {name}'
            facts = body_facts(parse_node_tree(body))
            if facts['reasons']:
                return f'{facts["reasons"][0]} (view {name})'
            seen_views.add(relid)
            return process_dependencies(facts, name, stack)

        def visit_routine(name, stack):
            if name in stack:
                return f'unsupported_call_chain: cyclic call {name}'
            if name in seen:
                return None
            routine = routines.get(name)
            if routine is None:
                return f'unresolved_signature: {name}'
            if routine['kind'] != 'f' or routine['language'] != 'sql':
                return f'unsupported_language: {name}'
            if routine['security_definer']:
                return f'unsupported_call_chain: SECURITY DEFINER {name}'
            if routine['volatility'] == 'v' or routine['configuration']:
                return f'unsupported_call_chain: volatile or configured {name}'
            if any(kind not in LITERAL_TYPES for kind in routine['argument_types']):
                return f'unsupported_type: argument of {name}'
            if not (routine['return_type'] in RESULT_TYPES
                    or (routine['returns_set'] and routine['return_type'] == 'record'
                        and routine['output_types']
                        and all(kind in RESULT_TYPES for kind in routine['output_types']))):
                return f'unsupported_type: result of {name}'
            if name == root and routine['argument_types'] != argument_types:
                return f'signature_mismatch: {name}'
            if current_definition_hash(name) != routine['definition_sha256']:
                return f'definition_changed_after_seal: {name}'
            if not routine['parsed']:
                if name not in legacy:
                    return f'unresolved_string_body: {name}'
                for relation in legacy[name]:
                    if relation_facts.get(relation) is not True:
                        return f'unresolved_or_unsupported_dependency: {relation}'
                    edges.append({'from': name, 'to': relation, 'kind': 'relation'})
                seen[name] = {'definition_sha256': routine['definition_sha256'], 'body': 'reviewed_legacy'}
                return None
            facts = body_facts(parse_node_tree(routine['body']))
            if facts['reasons']:
                return f'{facts["reasons"][0]} ({name})'
            seen[name] = {'definition_sha256': routine['definition_sha256'], 'body': 'parsed'}
            return process_dependencies(facts, name, stack)

        if object_kind == 'view':
            view_id = next((oid for oid, info in relation_map.items()
                            if info['name'] == root and info['relkind'] == 'v'), None)
            reason = (visit_view(view_id, root, ()) if view_id is not None
                      else f'unresolved_or_unsupported_dependency: view {root}')
        else:
            reason = visit_routine(root, ())
        return {'status': 'UNSUPPORTED' if reason else 'PASS', 'reason': reason,
                'signature': root, 'routines': seen, 'dependencies': edges}

    return check