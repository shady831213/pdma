"""Verify the native merge and recover the exact build and successful simulation inputs."""
import json
from pathlib import Path
import re
import shlex
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'tools/rtl-flow/coverage'))
from merge import fingerprint


def merged_runs(report):
    merge = json.loads((report / 'merge-result.json').read_text())
    runs = (report / 'regression-results.txt').read_text().splitlines()
    pairs = []
    for line in runs:
        if re.fullmatch(r'REJECTED mutation=\w+ diagnostic=\w+', line):
            continue
        match = re.fullmatch(r'PASS test=(\w+) seed=([1-9]\d*)', line)
        if not match:
            raise ValueError(f'Unsuccessful regression result: {line}')
        pairs.append(match.groups())
    databases = {Path(path).resolve() for path in (report / 'databases.list').read_text().splitlines()}
    if not pairs or len(set(pairs)) != len(pairs) or len(databases) != len(pairs):
        raise ValueError('Duplicate or missing successful run or database')
    inputs = set(map(Path, merge['input_fingerprints']))
    if not databases.issubset(inputs):
        raise ValueError('Simulation database missing from merge')
    compile_db, = inputs - databases
    build = compile_db.parent
    actual_pairs = {}
    for database in databases:
        directory = database.parent
        name = (directory / 'test.txt').read_text().strip()
        seed = (directory / 'seed.txt').read_text().strip()
        command = shlex.split((directory / 'invocation.txt').read_text())
        if (command[:3] != [str(build / 'simv'), f'+ntb_random_seed={seed}', f'+UVM_TESTNAME={name}']
                or Path(command[command.index('-cm_dir') + 1]).resolve() != database):
            raise ValueError(f'Simulation invocation does not match its design or database: {name}, {seed}')
        actual_pairs[name, seed] = directory
    if set(actual_pairs) != set(pairs):
        raise ValueError('Regression names or seeds do not match merged simulations')
    if not merge['complete'] or merge['source_records'] != len(merge['input_fingerprints']) - 1:
        raise ValueError('Incomplete simulation database merge')
    final = (report / 'merge/final/merged.vdb').resolve(strict=True)
    if Path(merge['merged_database']).resolve() != final or fingerprint(final) != merge['merged_fingerprint']:
        raise ValueError('Reviewed native database does not match the completed merge')
    return build, merge['merged_fingerprint'], actual_pairs
