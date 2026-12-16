"""Select DMA scenarios before launching simulations or reviewing coverage."""
import csv
from itertools import product
import json
import os
from pathlib import Path
import re
import sys

DMA = Path(__file__).resolve().parents[1]
RTL = DMA.parents[1] / 'rtl'
PLANS = DMA / 'plans'
sys.path.insert(0, str(RTL / 'flow'))
from configuration import resolve

# One base column and, where needed, extra seeds for a particular elaboration.
PROFILES = {
    'default': ('seeds_2ch', ('atomic-disabled-extra', 'direct_basic_2')),
    'direct-2ch-64': ('seeds_2ch', None),
    'direct-8ch-64': ('seeds_8ch', None),
    'managed-2ch-64': ('seeds_2ch', ('managed-extra', 'managed_2ch_64')),
    'managed-3ch-128': ('seeds_2ch', ('atomic-disabled-extra', 'split_wide_3')),
    'managed-8ch-64': ('seeds_8ch', None),
    'managed-8ch-512': ('seeds_8ch', ('managed-extra', 'managed_8ch_512')),
}


def test_list(suite):
    if suite not in ('dut', 'tb-selftest'):
        raise ValueError('PDMA_SUITE must be dut or tb-selftest')
    name = 'dut.list' if suite == 'dut' else 'tb-selftests.list'
    return (PLANS / name).read_text().splitlines()


def column(table, key):
    with (PLANS / f'{table}.tsv').open(newline='') as source:
        # A sparse row may omit the trailing empty column.
        rows = csv.DictReader(source, delimiter='\t', restval='')
        headers = rows.fieldnames or []
        if not {'test', key}.issubset(headers) or len(set(headers)) != len(headers):
            raise ValueError(f'Invalid {table} columns')
        seen = set()
        populated = False
        for row in rows:
            if None in row or row['test'] in seen or not any(v for k, v in row.items() if k != 'test'):
                raise ValueError(f'Malformed {table} row {rows.line_num}')
            seen.add(row['test'])
            if row[key]:
                populated = True
                for seed in row[key].split(','):
                    yield row['test'], seed
        if not populated:
            raise ValueError(f'No seeds in {table} column {key}')


def qualification(config):
    matches = [name for name in PROFILES
               if resolve(json.loads((RTL / 'profiles' / f'{name}.json').read_text())) == config]
    if len(matches) != 1:
        raise ValueError('Build must match exactly one qualification profile')
    base, extra = PROFILES[matches[0]]
    pairs = list(column('dual-atomic', base))
    if extra:
        pairs.extend(column(*extra))
    validate(pairs, 'dut')
    if set(test_list('dut')) != {test for test, _ in pairs}:
        raise ValueError('Qualification plan does not exercise every DUT test')
    return pairs


def validate(pairs, suite):
    allowed = set(test_list(suite))
    if not pairs or len(set(pairs)) != len(pairs):
        raise ValueError('Empty plan or duplicate test/seed pair')
    for test, seed in pairs:
        if test not in allowed or not re.fullmatch(r'[a-zA-Z_][a-zA-Z0-9_]*', test):
            raise ValueError(f'Unknown test for {suite}: {test}')
        if not re.fullmatch(r'[1-9][0-9]{0,8}', seed):
            raise ValueError(f'Invalid seed: {seed}')


def options(test, config):
    if test in ('pdma_multichannel_copy_test', 'pdma_reset_reordered_b_test', 'pdma_fetch_pressure_test'):
        return ['+PDMA_AXI_ACTIVITY']
    if test in ('pdma_atomic_word_test', 'pdma_atomic_return_error_test', 'pdma_atomic_split_status_test'):
        return ['+PDMA_AXI_ATOMIC']
    if test == 'pdma_sg_throughput_test' and config and config['memory_bits'] == 64:
        return ['+PDMA_SG_SPAN_BUDGET=157']
    return []


def main(build, seeds):
    suite = os.environ.get('PDMA_SUITE') or 'dut'
    tests = os.environ.get('PDMA_TESTS')
    config = None
    if '--qualification' in seeds:
        if (seeds != ['--qualification'] or suite != 'dut' or tests is not None
                or os.environ.get('PDMA_CLOCK_MODE', 'random') != 'random'):
            raise ValueError('Qualification requires the full DUT plan, random clocks and no overrides')
        config = json.loads((build / 'configuration.txt').read_text())
        pairs = qualification(config)
    else:
        selected = test_list(suite) if tests is None else tests.split()
        pairs = list(product(selected, seeds or '1 7 19 41 97 211 503 997'.split()))
        validate(pairs, suite)
    for test, seed in pairs:
        print(test, seed, *options(test, config))


if __name__ == '__main__':
    try:
        main(Path(sys.argv[1]), sys.argv[2:])
    except (KeyError, OSError, ValueError) as error:
        sys.exit(f'Invalid regression plan: {error}')
