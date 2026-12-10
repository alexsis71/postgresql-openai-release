"""Approved D02 comparison for finite PostgreSQL double precision results."""
from collections import Counter, defaultdict
from decimal import Decimal, InvalidOperation
from fractions import Fraction
from heapq import heappop, heappush
from math import isfinite


FLOAT_TYPE = 'double precision'


def declared_float(value):
    """Validate a declaration value before producing a PostgreSQL literal."""
    if type(value) not in (int, float, Decimal):
        raise ValueError('A floating-point declaration value must be a JSON number')
    number = Decimal(str(value))
    binary = float(number)
    if not isfinite(binary) or (not binary and not number.is_zero()):
        raise ValueError('A floating-point declaration value must fit finite double precision')
    return number


def tolerance(contract):
    spec = contract.get('tolerance')
    if not isinstance(spec, dict) or spec.keys() != {'kind', 'value'} or spec['kind'] != 'relative':
        raise ValueError('double precision requires a declared relative tolerance')
    value = spec['value']
    if type(value) not in (str, int, float, Decimal):
        raise ValueError('Relative tolerance must be a nonnegative finite decimal')
    try:
        decimal = Decimal(str(value))
    except InvalidOperation as exc:
        raise ValueError('Relative tolerance must be a nonnegative finite decimal') from exc
    if not decimal.is_finite() or decimal < 0:
        raise ValueError('Relative tolerance must be a nonnegative finite decimal')
    # PostgreSQL numeric's supported scale bounds the size of exact intermediates.
    if decimal.adjusted() > 131071 or decimal.as_tuple().exponent < -16383:
        raise ValueError('Relative tolerance exceeds the PostgreSQL numeric range')
    return Fraction(decimal)


def finite(value):
    # PostgreSQL emits NaN and infinities as JSON strings.
    return type(value) in (int, Decimal) and (type(value) is int or value.is_finite())


def relative_match(actual, reference, rate):
    return abs(actual - reference) <= rate * abs(reference)


def witness_sufficient(values, reference, rate):
    return (all(finite(value) and value != 0 for value in values) and (isinstance(reference, Fraction) or finite(reference))
            and all(abs(Fraction(value)) >= 10 * rate * abs(Fraction(reference)) for value in values))


def group_rows(rows, types):
    """Group by exact typed keys and reject non-finite float values."""
    last = f'c{len(types) - 1}'
    grouped = defaultdict(list)
    for row in rows:
        values = tuple(row[f'c{i}'] for i in range(len(types)))
        if any(kind == FLOAT_TYPE and value is not None and not finite(value)
               for kind, value in zip(types, values)):
            return None
        grouped[values[:-1]].append(row[last])
    return grouped


def group_matches(actual, reference, rate):
    if len(actual) != len(reference) or actual.count(None) != reference.count(None):
        return False
    points = sorted(Fraction(value) for value in actual if value is not None)
    intervals = []
    for value in reference:
        if value is not None:
            center = Fraction(value)
            margin = rate * abs(center)
            intervals.append((center - margin, center + margin))
    intervals.sort()
    # Match from left to right, choosing the eligible reference with the earliest upper bound.
    ends = []
    next_interval = 0
    for point in points:
        while next_interval < len(intervals) and intervals[next_interval][0] <= point:
            heappush(ends, intervals[next_interval][1])
            next_interval += 1
        if not ends or heappop(ends) < point:
            return False
    return True


def compare_rows(actual, reference, types, rate):
    groups_a = group_rows(actual, types)
    groups_r = group_rows(reference, types)
    if groups_a is None or groups_r is None or groups_a.keys() != groups_r.keys():
        return False
    if types[-1] != FLOAT_TYPE:
        return all(Counter(groups_a[key]) == Counter(groups_r[key]) for key in groups_r)
    return all(group_matches(groups_a[key], groups_r[key], rate) for key in groups_r)


def additivity_matches(whole, left, right, types, rate):
    grouped = [group_rows(rows, types) for rows in (whole, left, right)]
    if any(group is None for group in grouped):
        return False
    if any(len(values) != 1 or values[0] is None for group in grouped for values in group.values()):
        return False
    original, first, second = grouped
    if original.keys() != first.keys() | second.keys():
        return False
    for key, values in original.items():
        expected = Fraction(first.get(key, [0])[0]) + Fraction(second.get(key, [0])[0])
        if not relative_match(Fraction(values[0]), expected, rate):
            return False
    return True
