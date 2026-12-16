"""Run matched configurations and measure useful Copy bytes per memory clock."""
import argparse
import csv
from hashlib import sha256
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys

FLOW = Path(__file__).resolve().parent
ROOT = FLOW.parents[2]
sys.path.insert(0, str(FLOW.parent / 'coverage/report'))
sys.path.insert(0, str(ROOT / 'tools/rtl-flow'))
sys.path.insert(0, str(ROOT / 'rtl/flow'))
from configuration import resolve
from coverage_inputs import build_digests, matches_simulation, passing_log, verify_testbench
from snapshot_sources import identity

CHANNELS = (1, 2, 8)
WIDTHS = (32, 64, 128, 256, 512)
LENGTHS = {'zero_delay_short': 64, 'zero_delay_long': 16384,
           'zero_delay_stream': 65536, 'sg_throughput': 16384}
UNALIGNED = 'unaligned_throughput'
MULTI = 'multichannel_throughput'
MEASUREMENT_ARGS = ['+clock_mode=random', '+PDMA_INTERNAL_TIMING', '+PDMA_AXI_ACTIVITY']


def cases():
    for name in LENGTHS:
        yield f'pdma_{name}_test', 19
    yield f'pdma_{UNALIGNED}_test', 19
    for seed in (19, 41):
        yield f'pdma_{MULTI}_test', seed


def profile(channels, bits):
    base = json.loads((ROOT / 'rtl/profiles/managed-8ch-512.json').read_text())
    return dict(base, channels=channels, memory_bits=bits)


def prepare(root, key, channels, bits):
    config = root / f'{key}.json'
    with config.open('x') as out:
        json.dump(profile(channels, bits), out)
    subprocess.run(['bash', ROOT / 'rtl/flow/snapshot.sh', root / f'snap-{key}', config], check=True)


def run(root, key):
    snapshot = root / f'snap-{key}'
    build = root / f'build-{key}'
    subprocess.run(['bash', FLOW / 'compile.sh', snapshot, build], check=True)
    for test, seed in cases():
        directory = root / f'set-{key}' / test / f'seed-{seed}'
        subprocess.run(['bash', FLOW / 'run.sh', build, directory, test, str(seed),
                        *MEASUREMENT_ARGS], check=True)


def check_profile(config, channels, bits):
    # Even a single point must match the declared matrix, including fixed knobs.
    if config != resolve(profile(channels, bits)):
        raise ValueError(f'Build does not match the {channels}x{bits} bandwidth profile')


def build_identity(build, snapshot, channels, bits):
    digests = build_digests(build)
    verify_testbench(build, digests)
    names = ('configuration.txt', 'hardware.txt')
    for name in names:
        if sha256((build / name).read_bytes()).hexdigest() != digests[name]:
            raise ValueError(f'Compile input changed: {name}')
    config = json.loads((build / 'configuration.txt').read_text())
    check_profile(config, channels, bits)
    if ((snapshot / 'simulation-only.json').exists()
            or config != json.loads((snapshot / 'configuration.json').read_text())
            or (build / 'hardware.txt').read_text().strip() != identity(snapshot)):
        raise ValueError('Simulation and requested configuration differ')
    design = (snapshot / 'design.sha256').read_bytes()
    binding = f'{sha256(design).hexdigest()}  design.sha256'
    if binding not in (snapshot / 'snapshot.sha256').read_text().splitlines():
        raise ValueError('Unverified design source manifest')
    sources = [line for line in design.decode().splitlines()
               if not line.endswith('  root/pdma_rtl/Veryl.config.json')]
    return sources, digests['testbench.sha256'], (snapshot / 'compiler.txt').read_text()


def results(directory, test, seed):
    log = passing_log(directory, test).decode(errors='replace')
    args = shlex.split((directory / 'invocation.txt').read_text())
    if not args:
        raise ValueError(f'Missing invocation for {test}, seed {seed}')
    build = Path(args[0]).parent
    options = [arg for arg in args[3:] if arg.startswith('+')]
    if (not matches_simulation(args, build, directory / 'coverage.vdb', test, seed)
            or options != ['+UVM_VERBOSITY=UVM_LOW', *MEASUREMENT_ARGS]
            or (directory / 'test.txt').read_text().strip() != test
            or (directory / 'seed.txt').read_text().strip() != str(seed)
            or 'PDMA_INTERNAL_TIMING metric=core_request_roundtrip kind=payload_write ' not in log
            or 'PDMA_AXI_ACTIVITY peak_AR=' not in log):
        raise ValueError(f'Unexpected invocation for {test}, seed {seed}')
    return build, log


def records(log, label, count):
    rows = re.findall(rf'^UVM_INFO .*?\[{label}\] (.+)$', log, re.M)
    if len(rows) != count:
        raise ValueError(f'Expected {count} {label} records, found {len(rows)}')
    parsed = []
    for row in rows:
        fields = re.findall(r'(\w+)=\s*(\S+)', row)
        measurement = dict(fields)
        if len(measurement) != len(fields):
            raise ValueError(f'Ambiguous {label} measurement: {row}')
        parsed.append(measurement)
    return parsed


def unaligned_cycles(log, bits):
    """Check both physical beat counts and the descriptor-to-Fence interval."""
    row, = records(log, 'DRE_THROUGHPUT', 1)
    size = LENGTHS['zero_delay_long']
    cycles = int(row['descriptor_to_fence_cycles'])
    read, write = int(row['R']), int(row['W'])
    minimum = size * 8 // bits + 1  # both endpoints start inside a word
    if (int(row['width']) != bits or int(row['bytes']) != size
            or min(read, write) < minimum or max(read, write) > cycles
            or float(row['bytes_per_cycle']) != round(size / cycles, 4)):
        raise ValueError('Inconsistent unaligned Copy measurement')
    return cycles


def measure(root, key, channels, bits):
    build = None
    cycles = {}
    for test, seed in cases():
        path = root / f'set-{key}' / test / f'seed-{seed}'
        current, log = results(path, test, seed)
        if build and current != build:
            raise ValueError('Measurements use different simulators within one profile')
        build = current
        name = test.removeprefix('pdma_').removesuffix('_test')
        if name == UNALIGNED:
            cycles[name] = unaligned_cycles(log, bits)
            continue
        count = channels if name == MULTI else 1
        size = 16384 if name == MULTI else LENGTHS[name]
        beats = size * 8 // bits
        traffic = records(log, 'COPY_THROUGHPUT', 2 * count)
        for row, direction in zip(traffic, ['read', 'write'] * count):
            if (row['direction'] != direction or int(row['bytes']) != size
                    or int(row['beats']) != beats or int(row['bubbles']) < 0
                    or int(row['span_cycles']) != beats + int(row['bubbles'])
                    or (name.startswith('zero_delay_') and int(row['bubbles']))):
                raise ValueError(f'Invalid payload observation for {test}, seed {seed}')
        ends = records(log, 'COPY_END_TO_END', count)
        if any(int(x['bytes']) != size or int(x['descriptor_to_fence_cycles']) < beats for x in ends):
            raise ValueError('Invalid task boundaries')
        if name == MULTI:
            batch, = records(log, 'COPY_MULTI_BATCH', 1)
            total = int(batch['first_descriptor_to_last_fence_cycles'])
            if (int(batch['channels']) != channels or int(batch['payload_bytes']) != size * count
                    or total < size * count * 8 // bits or total < max(int(x['descriptor_to_fence_cycles']) for x in ends)):
                raise ValueError('Invalid batch boundaries')
            cycles[f'batch_{seed}'] = total
        else:
            cycles[name] = int(ends[0]['descriptor_to_fence_cycles'])
    delta = cycles['zero_delay_stream'] - cycles['zero_delay_long']
    if delta != (65536 - 16384) * 8 // bits:
        raise ValueError(f'{key}: extending the aligned Copy took {delta} cycles, expected {(65536 - 16384) * 8 // bits}')
    # R and W carry the same payload. Count it once, including batch contention.
    row = dict(channels=channels, bits=bits, **cycles,
               marginal_B_per_cycle=round((65536 - 16384) / delta, 4),
               stream_B_per_cycle=round(65536 / cycles['zero_delay_stream'], 4),
               unaligned_B_per_cycle=round(LENGTHS['zero_delay_long'] / cycles[UNALIGNED], 4),
               batch_B_per_cycle=round(channels * 16384 / max(cycles['batch_19'], cycles['batch_41']), 4))
    return row, build_identity(build, root / f'snap-{key}', channels, bits)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('prepare', 'run', 'report'))
    parser.add_argument('root', type=Path)
    parser.add_argument('--channels', type=int, choices=CHANNELS)
    parser.add_argument('--bits', type=int, choices=WIDTHS)
    args = parser.parse_args()
    root = args.root.resolve()
    rows = []
    reference = None
    for channels in ([args.channels] if args.channels else CHANNELS):
        for bits in ([args.bits] if args.bits else WIDTHS):
            key = f'{channels}x{bits}'
            if args.action == 'prepare':
                root.mkdir(parents=True, exist_ok=True)
                prepare(root, key, channels, bits)
            elif args.action == 'run':
                run(root, key)
            else:
                row, inputs = measure(root, key, channels, bits)
                if reference and inputs != reference:
                    raise ValueError(f'{key} has different sources, compiler or bench')
                if rows and rows[-1]['channels'] == channels:
                    for rate in ('stream_B_per_cycle', 'batch_B_per_cycle', 'unaligned_B_per_cycle'):
                        if row[rate] <= rows[-1][rate]:
                            raise ValueError(f'{key}: wider bus did not increase {rate}')
                reference = inputs
                rows.append(row)
    if rows:
        output = csv.DictWriter(sys.stdout, rows[0].keys(), lineterminator='\n')
        output.writeheader()
        output.writerows(rows)


if __name__ == '__main__':
    main()
