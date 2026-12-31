"""Verify the native merge and recover the exact build and successful simulation inputs."""
from hashlib import sha256
import json
from pathlib import Path
import re
import shlex
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[4] / 'tools/rtl-flow/coverage'))
from merge import fingerprint, source_records


# Entire reviewed testbench manifests, including functional coverage and the software oracle.
TESTBENCH = {
    # The passive Copy observer moved unchanged to the shared VIP package.
    'a2626202ddf67bdacabb8f6f67b0d29432bd8906989f4748c6e8285f1f6fa2ba',
    # Shared clocks and memory policy. Standalone DMA keeps direct addresses.
    '81f5b8d553c6751fbfe9fa7740bee04283cef7a52ca3aaade2f495525a20de9f',
    # Every configured channel reads WORK_SYNC and checks its own IRQ mask.
    '667b4352e70fb900f443c87acc851ea5246f26b48e6de445c4e37d592cfe8202',
    # Ordered Work readback in the register roles test and generated register model.
    '6646d05444f76952a650fc63286d119aaf90feb71d9dc4a1d8e474ff30c1356e',
    # Shared DMA VIP, bench-owned device reset and execution/scenario coverage.
    '294f816454d903b0188ad54f65648bad6e9cd021fdccec9f08a829688a9fb1be',
    # Outstanding global reset and queued read/write return pressure.
    'e3b68c744f0d3d7c9d371a90f5a5eae126e56a2a12dc6f07281b40b69f432f3f',
    # Independent execution queue checks and aligned, full-strobe Copy measurements.
    'd6add8d8e6d403a6ac8aa3d680de6cb6959779362c8998eb1022b71655aba9a2',
    # Configured burst-length sweep and beat-checked protocol-error injection.
    '87230bc79fdbcff61e5dcf786d42503a2022e717c4f3c372117759fd03a1a47c',
    # Admin write permission, concurrent Work access and diagnostic readback.
    'c253a7e8cfafc51d6b8f0e4623538099b9d6a58c6dc2244cbfcefe624123ecb1',
    # Direct and split AXI-Lite masters, independent role maps and per-port checks.
    '2dbba1f7646237785a08ea17a78d2b762b98a60efbd1863ba2f04a0e175e4303',
    # Checked-in SV integration wiring for the native Veryl tops.
    '2d22f1744cee8390546bfcaba299106a5a43c6f8a8074d97b15d1fc4c4493cee',
    # Registry cell names in the DUT bindings and the CDC custody test.
    '3810a5d77c5d35816a0db4cb9cdbb2c659d2255b02eda3c6b07c1655ff4bd01b',
    '2d32839cb688e9c75b66abeb37f2093dc9436c4f421e291e66aab160e021638a',
    '9aa428b9a2c4af273ad160c5b80a1cf4cb87233b50009168c066a84e5516fe03',
    '16e6ee7201853fafd4b4e2d3d31769964f8d43468ac1754c0677e631232174d9',
    'f4260d64400807465d3bf152a2106e466b03236c8a3c17e99916ba547e4de1d0',
    '5c9900775d0e420a4ce22e9b57d24bc29e9d5d0cc7b49fd4e99e55dcee00ef08',
}


def build_digests(build):
    digests = {}
    for line in (build / 'flow.sha256').read_text().splitlines():
        digest, path = line.split('  ', 1)
        name = Path(path).name
        if name in ('hardware.txt', 'testbench.sha256', 'snapshot.sha256', 'configuration.txt'):
            if name in digests:
                raise ValueError(f'Duplicate {name} in compilation record')
            digests[name] = digest
    return digests


def verify_testbench(build, digests=None):
    manifest = build / 'testbench.sha256'
    bindings = manifest.read_text().splitlines()
    if digests is None:
        digests = build_digests(build)
    if 'hardware.txt' in digests and digests.get(manifest.name) != sha256(manifest.read_bytes()).hexdigest():
        raise ValueError('Testbench manifest differs from the compilation record')
    if sha256('\n'.join(sorted(bindings)).encode()).hexdigest() not in TESTBENCH:
        raise ValueError('Testbench integration or checker sources require review')


def run_artifacts(directory, receipt):
    bindings = {}
    for line in (directory / receipt).read_text().splitlines():
        digest, name = line.split('  ', 1)
        if name in bindings:
            raise ValueError(f'Duplicate simulation artifact binding: {name}')
        bindings[name] = digest
    artifacts = {}
    for name in ('test.txt', 'seed.txt', 'invocation.txt', 'status.txt', 'simulation.log'):
        if name not in bindings:
            raise ValueError(f'Missing simulation artifact binding: {name}')
        artifacts[name] = (directory / name).read_bytes()
        if sha256(artifacts[name]).hexdigest() != bindings[name]:
            raise ValueError(f'Unverified simulation artifact: {directory / name}')
    return artifacts


def passing_log(directory, test):
    artifacts = run_artifacts(directory, 'artifacts.sha256')
    log = artifacts['simulation.log']
    if (artifacts['status.txt'].strip() != b'simulation_exit=0'
            or not re.search(rb'^PDMA_VIP_PASS test=' + re.escape(test.encode()) + rb'$', log, re.M)):
        raise ValueError(f'No passing simulation for {test} in {directory}')
    return log


def matches_simulation(args, build, database, test, seed):
    """Bind the simulator, seed, scenario and coverage destination to one run."""
    if args[:3] != [str(build / 'simv'), f'+ntb_random_seed={seed}', f'+UVM_TESTNAME={test}']:
        return False
    if any(arg.startswith(('+ntb_random_seed=', '+UVM_TESTNAME=')) for arg in args[3:]):
        return False
    if args.count('-cm_dir') != 1:
        return False
    target = args.index('-cm_dir') + 1
    return target < len(args) and args[target] == str(database)


def native_invocations(database):
    return {(Path(row['workdir']), row['seed'], tuple(shlex.split(row['cmdline'])))
            for row in source_records(database)}


def merged_runs(report, *, verify_logs=False):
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
    listed = [Path(path).resolve() for path in (report / 'databases.list').read_text().splitlines()]
    databases = set(listed)
    if not pairs or len(set(pairs)) != len(pairs) or len(databases) != len(pairs) or len(databases) != len(listed):
        raise ValueError('Duplicate or missing successful run or database')
    inputs = set(map(Path, merge['input_fingerprints']))
    if not databases.issubset(inputs):
        raise ValueError('Simulation database missing from merge')
    designs = inputs - databases
    if len(designs) != 1:
        raise ValueError('Expected exactly one simulation build database in merge inputs')
    compile_db = designs.pop()
    if compile_db.name != 'coverage.vdb' or fingerprint(compile_db) != merge['input_fingerprints'][str(compile_db)]:
        raise ValueError('Simulation build database differs from merge inputs')
    build = compile_db.parent
    actual_pairs = {}
    invocations = set()
    for database in databases:
        directory = database.parent
        name = (directory / 'test.txt').read_text().strip()
        seed = (directory / 'seed.txt').read_text().strip()
        command = shlex.split((directory / 'invocation.txt').read_text())
        if (not matches_simulation(command, build, database, name, seed)
                or any(arg.startswith('+checker_mutation=') for arg in command)):
            raise ValueError(f'Simulation invocation does not match its design or database: {name}, {seed}')
        actual_pairs[name, seed] = directory
        invocations.add((directory, seed, tuple(command)))
    if set(actual_pairs) != set(pairs):
        raise ValueError('Regression names or seeds do not match merged simulations')
    if not merge['complete'] or merge['source_records'] != len(merge['input_fingerprints']) - 1:
        raise ValueError('Incomplete simulation database merge')
    final = (report / 'merge/final/merged.vdb').resolve(strict=True)
    if Path(merge['merged_database']).resolve() != final or fingerprint(final) != merge['merged_fingerprint']:
        raise ValueError('Reviewed native database does not match the completed merge')
    origins = native_invocations(final)
    if origins != invocations:
        directory, seed, _ = next(iter(invocations ^ origins))
        raise ValueError(f'Reviewed simulation invocations differ from native source records: {directory}, seed {seed}')
    if verify_logs:
        for (test, _), directory in actual_pairs.items():
            passing_log(directory, test)
    return build, merge['merged_fingerprint'], actual_pairs
