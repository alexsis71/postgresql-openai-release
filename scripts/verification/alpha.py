"""Compile the open Alpha declarations on the isolated benchmark stand."""
from datetime import date, datetime
from decimal import Decimal
from fractions import Fraction
from hashlib import sha256
import json
import re

import float_policy
from float_policy import FLOAT_TYPE

IDENTIFIER = re.compile(r'[a-z_][a-z0-9_]*', re.ASCII)
INTEGER_RANGES = {
    'smallint': (-(2**15), 2**15-1),
    'integer': (-(2**31), 2**31-1),
    'bigint': (-(2**63), 2**63-1),
}
NUMERIC_TYPES = {*INTEGER_RANGES, 'numeric'}
TIMESTAMP_TYPE = 'timestamp without time zone'
PERIOD_TYPES = {'date', TIMESTAMP_TYPE}
RESULT_TYPES = NUMERIC_TYPES | PERIOD_TYPES | {'text', FLOAT_TYPE}
LITERAL_TYPES = RESULT_TYPES
ISO_TIMESTAMP = re.compile(r'[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,6})?')
CORE_PROPERTIES = {'P1', 'P2a', 'P2b', 'P4b', 'P8'}
AUX_PROPERTIES = {'P4a', 'P6', 'P11'}


class Unsupported(ValueError):
    """The declaration is outside the Alpha subset."""


def identifier(value):
    if not isinstance(value, str) or not IDENTIFIER.fullmatch(value) or len(value) > 63:
        raise Unsupported(f'Unsupported SQL identifier: {value!r}')
    return f'"{value}"'


def qualified(value):
    parts = value.split('.')
    if len(parts) != 2:
        raise Unsupported('A schema-qualified SQL name is required')
    return '.'.join(map(identifier, parts))


def timestamp_value(value):
    if not isinstance(value, str) or not ISO_TIMESTAMP.fullmatch(value):
        raise Unsupported('An ISO timestamp without a time zone is required')
    try:
        return datetime.fromisoformat(value)
    except ValueError as exc:
        raise Unsupported('Invalid ISO timestamp') from exc


def literal(value, kind):
    if kind not in LITERAL_TYPES:
        raise Unsupported(f'Unsupported literal type: {kind}')
    if value is None:
        return f'NULL::{kind}'
    if kind == FLOAT_TYPE:
        try:
            number = float_policy.declared_float(value)
        except ValueError as exc:
            raise Unsupported(str(exc)) from exc
        return f"'{number}'::{FLOAT_TYPE}"
    if kind == 'numeric' and (type(value) is int or isinstance(value, Decimal)):
        number = Decimal(value)
        if number.is_finite():
            return f"'{number}'::numeric"
    if kind == 'text' and isinstance(value, str) and '\x00' not in value:
        escaped = value.replace(chr(92), chr(92)*2).replace("'", "''")
        return f"E'{escaped}'::text"
    if kind == 'date' and isinstance(value, str):
        try:
            parsed = date.fromisoformat(value)
        except ValueError as exc:
            raise Unsupported('Invalid ISO date') from exc
        if value == parsed.isoformat():
            return f"DATE '{parsed.isoformat()}'"
    if kind == TIMESTAMP_TYPE:
        return f"TIMESTAMP '{timestamp_value(value).isoformat(sep=' ')}'"
    if kind in INTEGER_RANGES and type(value) is int:
        lower, upper = INTEGER_RANGES[kind]
        if lower <= value <= upper:
            return f"'{value}'::{kind}"
    raise Unsupported(f'Unsupported literal for {kind}: {value!r}')


def input_filters(source, values, *, include_constants=True):
    if values.keys() - {'starts','ends'} != set(source['filters'].values()):
        raise Unsupported('Each non-period argument must have a declared input filter')
    constants = source.get('constant_filters', {}) if include_constants else {}
    if constants.keys() & source['filters'].keys():
        raise Unsupported('An input column cannot be both parameter and constant filtered')
    parameter_values = {col:values[arg] for col,arg in source['filters'].items()}
    constant_values = {}
    for col, constant in constants.items():
        if constant['value'] is None:
            raise Unsupported('Constant equality filters require non-null values')
        constant_values[col] = literal(constant['value'], constant['type'])
    return ''.join(
        f' AND {identifier(col)} = {value}'
        for col,value in sorted((parameter_values | constant_values).items())
    )


def entity_probes(contract, args, values):
    probes = {}
    for name, entity in contract.get('entities', {}).items():
        if name not in args or name in ('starts','ends'):
            raise Unsupported('Entity must bind a declared non-period argument')
        if args[name][1] is not None:
            probes[name] = (
                f"EXISTS (SELECT 1 FROM {qualified(entity['relation'])} "
                f"WHERE {identifier(entity['key'])} = {values[name]})"
            )
    return probes


def empty_witness(contract, source, args, values):
    if 'empty_period' not in contract or contract['empty_period'] != contract['expected']:
        raise Unsupported('An explicit matching empty-period expectation is required')
    if any(value is None for _,value in args.values()):
        raise Unsupported('P2b cannot stand in for the NULL policy')
    day = identifier(source['date'])
    entities = entity_probes(contract,args,values)
    raw_filters = input_filters(source,values,include_constants=False)
    return f"""
WITH witness AS (
    SELECT count(*) AS raw_rows,
           count(*) FILTER (WHERE true{input_filters(source,values)}) AS eligible_rows
    FROM {qualified(source['relation'])}
    WHERE {day} >= {values['starts']} AND {day} < {values['ends']}{raw_filters}
)
SELECT json_build_object('raw_rows', raw_rows, 'eligible_rows', eligible_rows,
    'sufficient', raw_rows = 0 AND {' AND '.join(entities.values()) or 'true'})
FROM witness;
""".strip()


def null_witness(contract, args, values, case):
    if 'null_policy' not in contract or 'missing_entity' not in contract:
        raise Unsupported('P8 requires explicit NULL and missing-entity expectations')
    probes = entity_probes(contract,args,values)
    scenario = case.get('witness')
    nulls = [name for name,(_,value) in args.items() if value is None]
    if scenario == 'null':
        if len(nulls) != 1 or contract['null_policy'] != contract['expected']:
            raise Unsupported('P8 NULL probe requires one NULL and its declared expectation')
    elif scenario == 'missing_entity':
        absent = case.get('entity')
        if nulls or absent not in probes or contract['missing_entity'] != contract['expected']:
            raise Unsupported('P8 missing entity probe requires a declared entity and expectation')
        probes[absent] = 'NOT ' + probes[absent]
    else:
        raise Unsupported('Unknown P8 witness scenario')
    return ("SELECT json_build_object('sufficient', " + (' AND '.join(probes.values()) or 'true')
            + ", 'null_arguments', " + ("json_build_array(" + ', '.join(literal(n,'text') for n in nulls) + ")")
            + ", 'scenario', " + literal(scenario,'text') + ");")


def interior_split(args, split, prop):
    kind, start = args['starts']
    _, end = args['ends']
    if not isinstance(split, str):
        raise Unsupported(f'{prop} requires a declared split')
    point = literal(split, kind)
    if kind == TIMESTAMP_TYPE:
        start, split, end = map(timestamp_value, (start, split, end))
    if not start < split < end:
        raise Unsupported(f'{prop} requires an interior split')
    return point


def comparison_rate(contract):
    try:
        return float_policy.tolerance(contract)
    except ValueError as exc:
        raise Unsupported(str(exc)) from exc


def source_measure_sql(metric, measure):
    metric = '1::bigint' if metric == '*' else identifier(metric)
    if measure != FLOAT_TYPE:
        return metric, ''
    finite = f"{metric}::text NOT IN ('NaN','Infinity','-Infinity')"
    return (
        f'CASE WHEN {finite} THEN {metric}::text::numeric END',
        f'count(*) FILTER (WHERE NOT ({finite})) = 0',
    )


def additivity_queries(contract, source, args, values, candidate, split, measure):
    if contract['shape'] != 'scalar' or contract.get('additive') is not True:
        raise Unsupported('P1 requires an explicitly additive scalar contract')
    if measure != FLOAT_TYPE and contract.get('tolerance') != 0:
        raise Unsupported('This P1 subset requires explicitly exact comparison')
    if any(value is None for _,value in args.values()):
        raise Unsupported('P1 requires non-null arguments')
    point = interior_split(args, split, 'P1')
    day, metric = identifier(source['date']), source['measure']
    left, right = values['starts'], values['ends']
    observed_metric, finite_input = source_measure_sql(metric, measure)
    finite_column = f', {finite_input} AS finite_input' if finite_input else ''
    witness = f"""
WITH counts AS (
    SELECT count(*) FILTER (WHERE {day} < {point}) AS left_rows,
           count(*) FILTER (WHERE {day} >= {point}) AS right_rows,
           count(*) FILTER (WHERE {day} = {point}) AS split_rows,
           coalesce(sum({observed_metric}) FILTER (WHERE {day} < {point}), 0) AS left_sum,
           coalesce(sum({observed_metric}) FILTER (WHERE {day} >= {point}), 0) AS right_sum,
           coalesce(sum({observed_metric}) FILTER (WHERE {day} = {point}), 0) AS split_sum{finite_column}
    FROM {qualified(source['relation'])}
    WHERE {day} >= {left} AND {day} < {right}{input_filters(source,values)}
)
SELECT to_jsonb(counts) || jsonb_build_object('sufficient',
    left_rows > 0 AND right_rows > 0 AND split_rows > 0
    AND left_sum <> 0 AND right_sum <> 0 AND split_sum <> 0)
FROM counts;
""".strip()
    def call(**overrides):
        return f"{qualified(candidate)}({', '.join((values | overrides).values())})"
    calls = f"""
WITH observed AS MATERIALIZED (
    SELECT {call()} AS whole, {call(ends=point)} AS left_part,
           {call(starts=point)} AS right_part
)
""".rstrip()
    if measure == FLOAT_TYPE:
        return witness, (calls + f"""
SELECT json_build_object('whole', json_build_array(json_build_object('c0', whole)),
    'left', json_build_array(json_build_object('c0', left_part)),
    'right', json_build_array(json_build_object('c0', right_part)),
    'types_match', pg_typeof(whole) = '{measure}'::regtype
               AND pg_typeof(left_part) = '{measure}'::regtype
               AND pg_typeof(right_part) = '{measure}'::regtype)
FROM observed;
""").strip()
    compare = (calls + f"""
SELECT json_build_object('whole', whole, 'left', left_part, 'right', right_part,
    'difference', left_part::numeric + right_part::numeric - whole::numeric,
    'matches', pg_typeof(whole) = '{measure}'::regtype
               AND pg_typeof(left_part) = '{measure}'::regtype
               AND pg_typeof(right_part) = '{measure}'::regtype
               AND (whole::numeric = left_part::numeric + right_part::numeric) IS TRUE)
FROM observed;
""").strip()
    return witness, compare


def grouped_additivity_queries(contract, source, args, values, candidate, split, measure):
    """P4a: per-key metamorphic additivity over two disjoint sub-periods."""
    if contract['shape'] != 'keyed_rows' or contract.get('additive') is not True:
        raise Unsupported('P4a requires an explicitly additive keyed contract')
    if measure != FLOAT_TYPE and contract.get('tolerance') != 0:
        raise Unsupported('This P4a subset requires explicitly exact comparison')
    if not contract.get('key'):
        raise Unsupported('P4a requires declared key columns')
    if contract.get('omit_missing_keys') is not True:
        raise Unsupported('P4a requires a declared omit-missing-keys group rule')
    if any(value is None for _, value in args.values()):
        raise Unsupported('P4a requires non-null arguments')
    point = interior_split(args, split, 'P4a')
    day, metric = identifier(source['date']), source['measure']
    left, right = values['starts'], values['ends']
    observed_metric, finite_input = source_measure_sql(metric, measure)
    finite_column = f', {finite_input} AS finite_input' if finite_input else ''
    witness = f"""
WITH counts AS (
    SELECT count(*) FILTER (WHERE {day} < {point}) AS left_rows,
           count(*) FILTER (WHERE {day} >= {point}) AS right_rows,
           count(*) FILTER (WHERE {day} = {point}) AS split_rows,
           coalesce(sum({observed_metric}) FILTER (WHERE {day} < {point}), 0) AS left_sum,
           coalesce(sum({observed_metric}) FILTER (WHERE {day} >= {point}), 0) AS right_sum,
           coalesce(sum({observed_metric}) FILTER (WHERE {day} = {point}), 0) AS split_sum{finite_column}
    FROM {qualified(source['relation'])}
    WHERE {day} >= {left} AND {day} < {right}{input_filters(source,values)}
)
SELECT to_jsonb(counts) || jsonb_build_object('sufficient',
    left_rows > 0 AND right_rows > 0 AND split_rows > 0
    AND left_sum <> 0 AND right_sum <> 0 AND split_sum <> 0)
FROM counts;
""".strip()
    types = [key['type'] for key in contract['key']] + [measure]
    if measure == FLOAT_TYPE:
        source_keys = source.get('keys', [key['name'] for key in contract['key']])
        if len(source_keys) != len(contract['key']):
            raise Unsupported('P4a source keys must match declared key width')
        keys = ', '.join(map(identifier, source_keys))
        witness = witness.removesuffix('FROM counts;').rstrip() + f"""
       || jsonb_build_object('distinct_group_sums', (
            SELECT count(DISTINCT total) > 1
            FROM (
                SELECT sum({observed_metric}) AS total
                FROM {qualified(source['relation'])}
                WHERE {day} >= {left} AND {day} < {right}{input_filters(source,values)}
                GROUP BY {keys}
            ) AS grouped
        ))
FROM counts;
""".rstrip()
    columns = [f'c{i}' for i in range(len(types))]
    names = ', '.join(columns)
    key_columns = columns[:-1]
    measure_column = columns[-1]
    key_expr = 'jsonb_build_array(' + ', '.join(key_columns) + ')'

    def call(**overrides):
        return f"{qualified(candidate)}({', '.join((values | overrides).values())})"

    def typed(result):
        return ' AND '.join(
            f"pg_catalog.pg_typeof((SELECT {col} FROM {result} LIMIT 1)) = '{kind}'::regtype"
            for col, kind in zip(columns, types))

    calls = f"""
WITH whole AS MATERIALIZED (SELECT {names} FROM {call()} AS w({names})),
left_part AS MATERIALIZED (SELECT {names} FROM {call(ends=point)} AS l({names})),
right_part AS MATERIALIZED (SELECT {names} FROM {call(starts=point)} AS r({names}))
""".rstrip()
    if FLOAT_TYPE in types:
        return witness, calls + f"""
SELECT json_build_object('whole', {observed_rows_sql('whole')},
    'left', {observed_rows_sql('left_part')}, 'right', {observed_rows_sql('right_part')},
    'types_match', ({typed('whole')}) AND ({typed('left_part')}) AND ({typed('right_part')}));
""".rstrip()
    compare = (calls + f""",
w AS (SELECT {key_expr} AS k, {measure_column} AS m FROM whole),
l AS (SELECT {key_expr} AS k, {measure_column} AS m FROM left_part),
r AS (SELECT {key_expr} AS k, {measure_column} AS m FROM right_part),
lr AS (SELECT k, sum(m) AS m FROM (SELECT k, m FROM l UNION ALL SELECT k, m FROM r) s GROUP BY k),
dup AS (SELECT (SELECT count(*) <> count(DISTINCT k) FROM w)
            OR (SELECT count(*) <> count(DISTINCT k) FROM l)
            OR (SELECT count(*) <> count(DISTINCT k) FROM r) AS d),
keymismatch AS (SELECT (SELECT count(*) FROM (SELECT k FROM w EXCEPT SELECT k FROM lr) a)
                     + (SELECT count(*) FROM (SELECT k FROM lr EXCEPT SELECT k FROM w) b) AS n),
valmismatch AS (SELECT count(*) AS n FROM w JOIN lr ON w.k = lr.k WHERE w.m IS DISTINCT FROM lr.m),
nullmeas AS (SELECT (SELECT count(*) FROM w WHERE m IS NULL)
                  + (SELECT count(*) FROM l WHERE m IS NULL)
                  + (SELECT count(*) FROM r WHERE m IS NULL) AS n)
SELECT json_build_object(
    'types_match', ({typed('whole')}) AND ({typed('left_part')}) AND ({typed('right_part')}),
    'duplicate_keys', (SELECT d FROM dup),
    'key_set_mismatch', (SELECT n FROM keymismatch) > 0,
    'value_mismatch', (SELECT n FROM valmismatch) > 0,
    'null_measures', (SELECT n FROM nullmeas) > 0,
    'matches', ({typed('whole')}) AND ({typed('left_part')}) AND ({typed('right_part')})
               AND NOT (SELECT d FROM dup) AND (SELECT n FROM keymismatch) = 0
               AND (SELECT n FROM valmismatch) = 0 AND (SELECT n FROM nullmeas) = 0
);
""").strip()
    return witness, compare


def structural_facts_sql(object_name):
    """P6: catalog structure of a uniquely named object (no candidate execution)."""
    schema, _, name = object_name.partition('.')
    return f"""
SELECT coalesce(json_build_object(
    'argument_types', ARRAY(SELECT format_type(t,NULL) FROM unnest(p.proargtypes) t),
    'return_type', format_type(p.prorettype,NULL),
    'returns_set', p.proretset,
    'output_columns', coalesce((SELECT json_agg(json_build_object('name', pn, 'type', format_type(pt,NULL)) ORDER BY ord)
        FROM unnest(p.proallargtypes,p.proargmodes,p.proargnames) WITH ORDINALITY AS t(pt,pm,pn,ord)
        WHERE pm IN ('o','t','b')), '[]'::json)
), json_build_object('ambiguous', true))
FROM pg_proc p
WHERE p.proname = {literal(name,'text')}
  AND p.pronamespace = (SELECT oid FROM pg_namespace WHERE nspname = {literal(schema,'text')});
""".strip()


def structural_matches(facts, contract):
    """P6: structural conformance only; key presence is not a uniqueness proof."""
    if facts.get('ambiguous') or facts.get('missing'):
        return {'matches': False, 'checks': {'resolved': False}, 'facts': facts}
    checks = {}
    if contract.get('object_kind') == 'view':
        expected = [(c['name'], c['type']) for c in contract['result_columns']]
        actual = [(c['name'], c['type']) for c in facts['output_columns']]
        key_names = {key['name'] for key in contract.get('key', [])}
        checks = {'result_shape': facts['kind'] == 'v', 'columns': actual == expected,
                  'key_present': key_names <= {name for name, _ in actual}}
        return {'matches': all(checks.values()), 'checks': checks, 'facts': facts,
                'key_uniqueness_proven': False}
    declared_args = [arg['type'] for arg in contract['arguments']]
    checks['argument_types'] = facts['argument_types'] == declared_args
    columns = contract['result_columns']
    actual_columns = [(c['name'], c['type']) for c in facts['output_columns']]
    if contract['shape'] == 'scalar':
        checks['result_shape'] = (not facts['returns_set']) and facts['return_type'] == columns[0]['type']
        checks['columns'] = not actual_columns
        checks['key_present'] = True
    else:
        checks['result_shape'] = facts['returns_set'] and facts['return_type'] == 'record'
        checks['columns'] = actual_columns == [(c['name'], c['type']) for c in columns]
        key_names = {k['name'] for k in contract.get('key', [])}
        checks['key_present'] = key_names <= {c['name'] for c in facts['output_columns']}
    return {'matches': all(checks.values()), 'checks': checks, 'facts': facts,
            'key_uniqueness_proven': False}


def observed_rows_sql(relation):
    return (f"COALESCE((SELECT json_agg(to_jsonb(r) ORDER BY to_jsonb(r)) "
            f"FROM {relation} r), '[]'::json)")


def result_types(contract, measure):
    if contract.get('object_kind') == 'view':
        return [column['type'] for column in contract['result_columns']]
    if contract['shape'] == 'scalar':
        return [measure]
    return [key['type'] for key in contract['key']] + [measure]


def repeatability_queries(contract, args, values, candidate, measure):
    """P11: two separate real invocations compared as typed multisets."""
    if any(value is None for _, value in args.values()):
        raise Unsupported('P11 requires non-null arguments')
    types = result_types(contract, measure)
    columns = [f'c{i}' for i in range(len(types))]
    names = ', '.join(columns)
    call = qualified(candidate)
    if contract.get('object_kind') != 'view':
        call += f"({', '.join(values.values())})"

    def typed(result):
        return 'json_build_array(' + ', '.join(
            f"pg_catalog.pg_typeof((SELECT {col} FROM {result} LIMIT 1))::text" for col in columns) + ')'

    compare = f"""
WITH first_call AS MATERIALIZED (SELECT {names} FROM {call} AS f({names})),
second_call AS MATERIALIZED (SELECT {names} FROM {call} AS s({names}))
SELECT json_build_object(
    'first', coalesce((SELECT json_agg(to_jsonb(f) ORDER BY to_jsonb(f)) FROM first_call f), '[]'::json),
    'second', coalesce((SELECT json_agg(to_jsonb(s) ORDER BY to_jsonb(s)) FROM second_call s), '[]'::json),
    'first_types', {typed('first_call')},
    'second_types', {typed('second_call')}
);
""".strip()
    return None, compare


def canonical_value(value):
    """Canonical numeric value preserving precision; 22.00 and 22 compare equal."""
    if value is None or isinstance(value, (bool, str)):
        return value
    if isinstance(value, (int, float, Decimal)):
        number = Decimal(str(value))
        if number.is_zero():
            return '0'
        fixed = format(number, 'f')
        return fixed.rstrip('0').rstrip('.') if '.' in fixed else fixed
    return value


def multiset_key(rows):
    """Order-insensitive canonical key for a typed multiset of result rows."""
    return sorted(json.dumps({k: canonical_value(v) for k, v in row.items()}, sort_keys=True)
                  for row in rows)


def repeatability_matches(diff):
    """Order-insensitive typed multiset comparison of two invocation results by value."""
    if diff['first_types'] != diff['second_types']:
        return False
    return multiset_key(diff['first'] or []) == multiset_key(diff['second'] or [])


def compile_check(declaration, contract, source, case, prop):
    if prop not in CORE_PROPERTIES | AUX_PROPERTIES or prop not in declaration['properties']:
        raise Unsupported(f'Unsupported property: {prop}')
    if contract.get('object_kind') == 'view':
        return compile_view_check(declaration, contract, case, prop)
    period_type = declaration['period']['type']
    if (period_type not in PERIOD_TYPES
            or declaration['period'] != {'type':period_type,'start_inclusive':True,'end_inclusive':False}):
        raise Unsupported('Only half-open date and timestamp periods are supported')
    shape = contract['shape']
    measure = declaration['measure']['type']
    if shape == 'scalar':
        types = [measure]
        expected = [[contract['expected']]]
    elif shape == 'keyed_rows':
        types = [key['type'] for key in contract['key']] + [measure]
        expected = contract['expected']
        if len(types) < 2:
            raise Unsupported('Keyed results require declared keys')
    else:
        raise Unsupported(f'Unsupported result shape: {shape}')
    if any(kind not in RESULT_TYPES for kind in types):
        raise Unsupported('Unsupported key or result type')
    if FLOAT_TYPE in types and prop != 'P6':
        if measure == FLOAT_TYPE:
            comparison_rate(contract)
        for row in expected:
            for value, kind in zip(row, types):
                if kind == FLOAT_TYPE:
                    literal(value, kind)
    if prop in ('P1', 'P2a', 'P4a') and measure not in NUMERIC_TYPES | {FLOAT_TYPE}:
        raise Unsupported(f'{prop} requires a numeric measure')
    if any(len(row) != len(types) for row in expected):
        raise Unsupported('Expected row width differs from declared types')
    args = {arg['name']:(arg['type'],arg['value']) for arg in contract['arguments']}
    if len(args) != len(contract['arguments']):
        raise Unsupported('Argument names must be unique')
    override = case.get('arguments', {})
    if set(override) - args.keys() or any(name not in ('starts','ends') for name in override):
        raise Unsupported('Only period-boundary probes may override approved arguments')
    for name, value in override.items():
        args[name] = (args[name][0], value)
    limits = [args.get(name) for name in ('starts','ends')]
    if any(bound is None or bound[0] != period_type for bound in limits):
        raise Unsupported('Start and end arguments must match the declared period type')
    values = {name:literal(value, kind) for name,(kind,value) in args.items()}
    start, end = (bound[1] for bound in limits)
    if period_type == TIMESTAMP_TYPE:
        start, end = (timestamp_value(bound) if bound is not None else None for bound in (start, end))
    if prop in ('P1', 'P2a', 'P2b', 'P4a') and (start is None or end is None or start >= end):
        raise Unsupported(f'{prop} requires a non-empty ordered period')
    if start is not None and end is not None and start > end:
        raise Unsupported('Reversed periods are outside the Alpha subset')
    signature = contract['object'].partition('(')
    if signature[1] != '(' or signature[2] != ','.join(kind for kind,_ in args.values()) + ')':
        raise Unsupported('Declared function signature differs from argument types')
    qualified(signature[0])
    if prop not in ('P1','P2a') and override:
        raise Unsupported(f'{prop} requires the exact declared invocation')
    if prop == 'P1':
        return additivity_queries(contract, source, args, values, case['object'], case.get('split'), measure)
    if prop == 'P4a':
        return grouped_additivity_queries(contract, source, args, values, case['object'], case.get('split'), measure)
    if prop == 'P6':
        return None, structural_facts_sql(case['object'])
    if prop == 'P11':
        return repeatability_queries(contract, args, values, case['object'], measure)

    call = f"{qualified(case['object'])}({', '.join(values.values())})"
    compare = fixture_comparison_sql(types, expected, call)
    witness = None
    if prop == 'P2a':
        day = identifier(source['date'])
        metric = source['measure']
        observed_metric, finite_input = source_measure_sql(metric, measure)
        finite_check = ''
        if finite_input:
            reference = ', '.join(['0'] + [f'abs({literal(row[-1], measure)}::text::numeric)' for row in expected])
            finite_check = f", 'finite_input', {finite_input}, 'reference', greatest({reference})"
        filters = input_filters(source,values)
        witness = f"""
SELECT json_build_object(
    'left', COALESCE(SUM({observed_metric}) FILTER (WHERE {day} = {values['starts']}), 0),
    'right', COALESCE(SUM({observed_metric}) FILTER (WHERE {day} = {values['ends']}), 0){finite_check}
)
FROM {qualified(source['relation'])}
WHERE {day} IN ({values['starts']}, {values['ends']}){filters};
""".strip()
    elif prop == 'P2b':
        witness = empty_witness(contract,source,args,values)
    elif prop == 'P8':
        witness = null_witness(contract,args,values,case)
    return witness, compare


def compile_view_check(declaration, contract, case, prop):
    if prop not in {'P4b', 'P6', 'P11'}:
        raise Unsupported(f'{prop} requires a function-shaped contract')
    if contract['shape'] != 'keyed_rows' or contract.get('arguments') or case.get('arguments'):
        raise Unsupported('View contracts require tabular results and no invocation arguments')
    qualified(contract['object'])
    target = qualified(case['object'])
    measure = declaration['measure']['type']
    types = result_types(contract, measure)
    if not types or any(kind not in RESULT_TYPES for kind in types):
        raise Unsupported('Unsupported view result type')
    if prop == 'P6':
        schema, name = case['object'].split('.')
        return None, f"""
SELECT coalesce((SELECT json_build_object('kind', c.relkind, 'output_columns',
    coalesce((SELECT json_agg(json_build_object('name', a.attname, 'type',
        format_type(a.atttypid,NULL)) ORDER BY a.attnum) FROM pg_attribute a
        WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped), '[]'::json))
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname={literal(schema,'text')} AND c.relname={literal(name,'text')}),
  '{{"missing":true}}'::json);
""".strip()
    if FLOAT_TYPE in types and measure == FLOAT_TYPE:
        comparison_rate(contract)
    if prop == 'P11':
        return repeatability_queries(contract, {}, {}, case['object'], measure)
    expected = contract['expected']
    if any(len(row) != len(types) for row in expected):
        raise Unsupported('Expected row width differs from declared types')
    return None, fixture_comparison_sql(types, expected, target)


def fixture_comparison_sql(types, expected, call):
    columns = [f'c{i}' for i in range(len(types))]
    names = ', '.join(columns)
    if expected:
        entries = [
            '(' + ', '.join(literal(value, kind) for value,kind in zip(row,types)) + ')'
            for row in expected
        ]
        expected_sql = 'VALUES ' + ', '.join(entries)
    else:
        expected_sql = 'SELECT ' + ', '.join(f'NULL::{kind}' for kind in types) + ' WHERE false'
    type_checks = ' AND '.join(
        f"pg_catalog.pg_typeof((SELECT {col} FROM actual LIMIT 1)) = '{kind}'::regtype"
        for col,kind in zip(columns,types)
    )
    # Non-numeric values can have no common SQL type with a mismatched candidate.
    # Keep the type verdict independent of the row differences in that case.
    if FLOAT_TYPE in types:
        return f"""
WITH expected({names}) AS ({expected_sql}),
actual({names}) AS MATERIALIZED (SELECT * FROM {call})
SELECT json_build_object('types_match', {type_checks},
    'actual', {observed_rows_sql('actual')}, 'expected', {observed_rows_sql('expected')});
""".strip()
    return exact_comparison_sql(types, names, expected_sql, call, type_checks)


def exact_comparison_sql(types, names, expected_sql, call, type_checks):
    if all(kind in NUMERIC_TYPES for kind in types):
        expected_rows, actual_rows = 'SELECT * FROM expected', 'SELECT * FROM actual'
        missing_value, unexpected_value = 'to_jsonb(m)', 'to_jsonb(u)'
    else:
        expected_rows = 'SELECT to_jsonb(r) AS row FROM expected r'
        actual_rows = 'SELECT to_jsonb(r) AS row FROM actual r'
        missing_value, unexpected_value = 'm.row', 'u.row'
    compare = f"""
WITH expected({names}) AS ({expected_sql}),
actual({names}) AS MATERIALIZED (SELECT * FROM {call}),
missing AS ({expected_rows} EXCEPT ALL {actual_rows}),
unexpected AS ({actual_rows} EXCEPT ALL {expected_rows})
SELECT json_build_object(
    'types_match', {type_checks},
    'missing', COALESCE((SELECT jsonb_agg({missing_value} ORDER BY {missing_value}) FROM missing m), '[]'::jsonb),
    'unexpected', COALESCE((SELECT jsonb_agg({unexpected_value} ORDER BY {unexpected_value}) FROM unexpected u), '[]'::jsonb)
);
""".strip()
    return compare


def float_witness_sufficient(probe, prop, rate):
    if not probe['finite_input']:
        return False
    if prop == 'P2a':
        return float_policy.witness_sufficient([probe['left'], probe['right']],
                                               probe['reference'], rate)
    if not probe['sufficient'] or not probe.get('distinct_group_sums', True):
        return False
    if prop == 'P4a':
        return True
    values = [probe['left_sum'], probe['right_sum'], probe['split_sum']]
    reference = Fraction(values[0]) + Fraction(values[1])
    return float_policy.witness_sufficient(values, reference, rate)


def float_comparison_matches(diff, prop, types, rate):
    if prop == 'P11':
        return (diff['first_types'] == diff['second_types'] == types
                and float_policy.compare_rows(diff['second'], diff['first'], types, rate))
    if not diff['types_match']:
        return False
    if prop in ('P1', 'P4a'):
        return float_policy.additivity_matches(diff['whole'], diff['left'], diff['right'], types,
                                               rate if types[-1] == FLOAT_TYPE else 0)
    return float_policy.compare_rows(diff['actual'], diff['expected'], types, rate)


def checksum(data):
    return sha256(data).hexdigest()


def execute_check(sql, declaration, contract, source, case, prop, *, database='train', reader='train_reader', screen=None):
    def query(statement):
        return json.loads(sql(
            database, f'BEGIN READ ONLY; SET LOCAL ROLE {identifier(reader)}; '
            'SET LOCAL search_path = pg_catalog; ' + float_context + statement + ' ROLLBACK;'
        ), parse_float=Decimal)

    record = {'contract':contract['id'],'candidate':case['object'],'property':prop,
              'arguments':case.get('arguments', {}), 'candidate_invoked':False}
    if 'id' in case:
        record['case'] = case['id']
    if 'gate' in case:
        record['gate'] = case['gate']
    if 'authority' in case:
        record['authority'] = case['authority']
    try:
        try:
            witness_sql, compare_sql = compile_check(declaration, contract, source, case, prop)
        except (KeyError, TypeError, AttributeError) as exc:
            raise Unsupported(f'Malformed declaration: {exc}') from exc
        measure = declaration['measure']['type']
        types = result_types(contract, measure)
        rate = None
        if FLOAT_TYPE in types and prop != 'P6':
            rate = comparison_rate(contract) if measure == FLOAT_TYPE else Fraction(0)
        float_context = 'SET LOCAL extra_float_digits = 3; ' if rate is not None else ''
        record['sql_sha256'] = {'comparison':checksum(compare_sql.encode())}
        if prop != 'P6':
            if screen is None:
                raise RuntimeError('Candidate screening is required before execution')
            if contract.get('object_kind') == 'view':
                admission = screen(case['object'], [], object_kind='view')
            else:
                admission = screen(case['object'], [arg['type'] for arg in contract['arguments']])
            record['screening'] = admission
            if admission['status'] != 'PASS':
                return dict(record,status='UNSUPPORTED',reason=admission['reason'])
        if witness_sql:
            record['sql_sha256']['witness'] = checksum(witness_sql.encode())
            probe = query(witness_sql)
            if prop == 'P2a':
                record['input_boundary_sums'] = probe
                sufficient = all(probe.values())
            else:
                record['witness'] = probe
                sufficient = probe['sufficient'] is True
            if measure == FLOAT_TYPE and prop in ('P1', 'P2a', 'P4a'):
                sufficient = float_witness_sufficient(probe, prop, rate)
            if not sufficient:
                reason = ('missing nonzero input boundary witness' if prop == 'P2a'
                          else 'insufficient input witness')
                return dict(record,status='INCONCLUSIVE',reason=reason)
            if prop == 'P2a' and case.get('arguments'):
                return dict(record,status='UNSUPPORTED',reason='no approved expectation for probe interval')
        if prop != 'P6':
            record['candidate_invoked'] = True
        diff = query(compare_sql)
        if prop == 'P6':
            comparison = structural_matches(diff, contract)
            return dict(record,status='PASS' if comparison['matches'] else 'FAIL',comparison=comparison)
        if rate is not None:
            match = float_comparison_matches(diff, prop, types, rate)
            return dict(record,status='PASS' if match else 'FAIL',comparison=diff)
        if prop == 'P11':
            match = repeatability_matches(diff)
            return dict(record,status='PASS' if match else 'FAIL',comparison=diff)
        match = diff['matches'] if prop in ('P1', 'P4a') else (
            diff['types_match'] and not diff['missing'] and not diff['unexpected']
        )
        return dict(record,status='PASS' if match else 'FAIL',comparison=diff)
    except Unsupported as exc:
        return dict(record,status='UNSUPPORTED',reason=str(exc))
    except (RuntimeError, ValueError) as exc:
        return dict(record,status='ERROR',reason=str(exc))
