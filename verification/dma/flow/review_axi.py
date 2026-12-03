"""Report port-specific AXI VIP coverage and independent DMA memory handshake witnesses."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys

from axi_returns import TRACE_TESTS, atomic_goals, atomic_samples
from axi_vip import report_bins
from coverage_inputs import merged_runs


COPY = 'pdma_multichannel_copy_test'
RESET = 'pdma_reset_reordered_b_test'
FETCH = 'pdma_fetch_pressure_test'
ACTIVITY = re.compile(
    rb'^PDMA_AXI_ACTIVITY peak_AR=(\d+) peak_AW=(\d+) RLAST_overtakes=(\d+) B_overtakes=(\d+) '
    rb'interleaved_R_switches=(\d+) peak_partial_RIDs=(\d+)$', re.M)


def witness_logs(runs, tests, flag):
    for (test, seed), directory in sorted(runs.items()):
        if test not in tests:
            continue
        args = shlex.split((directory / 'invocation.txt').read_text())
        if flag not in args:
            continue
        manifest = (directory / 'artifacts.sha256').read_text().splitlines()
        bound = {line.partition('  ')[2] for line in manifest}
        if not {'simulation.log', 'status.txt', 'invocation.txt'} <= bound:
            raise ValueError(f'Incomplete pin witness manifest for {test} seed {seed}')
        subprocess.run(['sha256sum', '--check', '--status', 'artifacts.sha256'], cwd=directory, check=True)
        log = (directory / 'simulation.log').read_bytes()
        if ((directory / 'status.txt').read_text().strip() != 'simulation_exit=0'
                or f'PDMA_VIP_PASS test={test}'.encode('ascii') not in log.splitlines()):
            raise ValueError(f'No passing pin witness from {test} seed {seed}')
        yield test, int(seed), log


def pin_samples(runs):
    samples = []
    for test, seed, log in witness_logs(runs, (COPY, RESET, FETCH), '+PDMA_AXI_ACTIVITY'):
        fetch = re.findall(rb'^PDMA_AXI_FETCH id=0 peak_AR=(\d+)$', log, re.M)
        if len(fetch) > 1:
            raise ValueError(f'Duplicate Fetch sample from {test} seed {seed}')
        rows = ACTIVITY.findall(log)
        if len(rows) != 1:
            raise ValueError(f'Expected one final AXI activity sample from {test} seed {seed}')
        fields = ('peak_ar', 'peak_aw', 'r_overtakes', 'b_overtakes', 'interleaves', 'partial_rids')
        samples.append(dict(zip(fields, map(int, rows[0])), test=test, seed=seed, fetch_peak=int(fetch[0]) if fetch else None))
    return samples


def pin_goals(samples, config):
    def witnessed(test, minimum):
        return any(row['test'] == test and all(row[k] >= v for k, v in minimum.items()) for row in samples)

    checks = {}
    if config['read_outstanding'] > 1:
        if config['prefetch_depth'] > 1:
            checks['same_id_fetch_reads'] = any(row['test'] in (COPY, FETCH) and (row['fetch_peak'] or 0) >= 2
                                               for row in samples)
        checks['cross_id_read_completion'] = witnessed(COPY, {'peak_ar': 2, 'r_overtakes': 1})
        if config['burst_beats'] > 1:
            checks['overlapping_read_bursts'] = witnessed(COPY, {'partial_rids': 2, 'interleaves': 1})
    if config['write_outstanding'] > 1 and config['channels'] > 1:
        checks['peer_b_during_reset'] = witnessed(RESET, {'peak_aw': 2, 'b_overtakes': 1})
    return checks


def review(report):
    build, database, runs = merged_runs(report)
    config_file = build / 'configuration.txt'
    config = json.loads(config_file.read_text())
    config_hash = sha256(config_file.read_bytes()).hexdigest()
    if f'{config_hash}  {config_file}' not in (build / 'flow.sha256').read_text().splitlines():
        raise ValueError('AXI profile does not match the simulation build')
    raw = (report / 'dma/group-bins/grpinfo.txt').read_bytes()
    source = json.loads((report / 'dma/group-source.json').read_text())
    if source != {'database': database, 'sha256': sha256(raw).hexdigest()}:
        raise ValueError('AXI coverage pages do not match the completed merge')
    result = report_bins(raw.decode(), config)
    samples = pin_samples(runs)
    atomics = [dict(row, test=test, seed=seed)
               for test, seed, log in witness_logs(runs, TRACE_TESTS, '+PDMA_AXI_ATOMIC')
               for row in atomic_samples(log, config)]
    result.update(database=database, passing_runs=len(runs), configuration=config,
                  pin_samples=samples, pin_checks=pin_goals(samples, config),
                  atomic_samples=atomics, atomic_checks=atomic_goals(atomics, config))
    return result


def closed(result):
    return (all(b['hit'] for b in result['required_vip_bins']) and
            all(result['pin_checks'].values()) and all(result['atomic_checks'].values()))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path, help='Completed flow/coverage.sh report')
    parser.add_argument('--require-closure', action='store_true', help='Require all selected VIP bins and pin checks')
    args = parser.parse_args()
    result = review(args.report.resolve())
    json.dump(result, sys.stdout, indent=2)
    print()
    if args.require_closure and not closed(result):
        sys.exit(1)
