"""Apply the reviewed DMA instance/bin dispositions to a completed raw URG report."""
import argparse
import csv
from dataclasses import dataclass
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import sys

from coverage_points import DUT, WRAPPER, instances, inventory
from coverage_inputs import merged_runs


REVIEWS = Path(__file__).resolve().parents[1] / 'coverage'
SNAPSHOTS = {
    2: 'f5d148647e3452c471b451a981e1c22894d8cf69242e55d752b066d5d30bf0e0',
    8: '8e29911bafdd68e9c6dcdd8fbc9b55e621491a856017ee8cb4593ece53461c04',
}
# Both reviewed wrappers bind the same DUT and protocol assertions. The
# second also connects the passive ATOP request/response observation pins.
TB_BINDINGS = {
    '2f203ce496c69f232364606eaa02fc0fcb14f04acfaaa910a20bc4351b3430c1',
    '4eac32a1942cdd19df2d5566e7654e30ef2fd7c605752a3efe474de8c5ddba73',
}


def bound_inputs(report, snapshot):
    build, database, pairs = merged_runs(report)
    channels = json.loads((snapshot / 'configuration.json').read_text())['channels']
    manifest = snapshot / 'snapshot.sha256'
    digest = sha256(manifest.read_bytes()).hexdigest()
    if SNAPSHOTS.get(channels) != digest:
        raise ValueError('RTL snapshot requires a new coverage review')
    if f'{digest}  {manifest}' not in (build / 'flow.sha256').read_text().splitlines():
        raise ValueError('Coverage executable and reviewed snapshot do not match')
    bindings = [line for line in (build / 'testbench.sha256').read_text().splitlines()
                if line.split(maxsplit=1)[1].startswith(('tb/', 'checkers/'))]
    if sha256('\n'.join(sorted(bindings)).encode()).hexdigest() not in TB_BINDINGS:
        raise ValueError('Testbench integration or checker sources require review')
    subprocess.run(['sha256sum', '--check', '--status', 'snapshot.sha256'], cwd=snapshot, check=True)
    return channels, digest, database, {test for test, _ in pairs}


@dataclass(frozen=True)
class Bin:
    metric: str
    owner: str
    site: str
    outcome: str
    detail: str

    @classmethod
    def from_point(cls, point):
        detail = point['detail'] if point['metric'] in ('port', 'condition') else ''
        return cls(point['metric'], point['owner'], point['site'], point['outcome'], detail)


def dispositions(channels, rows):
    reasons = json.loads((REVIEWS / 'reasons.json').read_text())
    root = Path(__file__).resolve().parents[3]
    for name, review in reasons.items():
        if not review.get('reason', '').strip() or not review.get('evidence', '').strip():
            raise ValueError(f'Missing rationale or evidence for {name}')
        for reference in review['evidence'].split('; '):
            source = (root / reference.partition('#')[0]).resolve()
            if not source.is_relative_to(root) or not source.is_file():
                raise ValueError(f'Missing repository evidence for {name}: {reference}')
    rules = {}
    with (REVIEWS / 'points.tsv').open() as stream:
        table = csv.reader(stream, delimiter='\t')
        if next(table) != 'profiles reason metric owner site outcome detail'.split():
            raise ValueError('Unexpected coverage review columns')
        for profiles, reason, metric, owner, site, outcome, detail in table:
            if str(channels) not in profiles.split(','):
                continue
            if reason not in reasons:
                raise ValueError(f'Unknown coverage rationale {reason}')
            ports = ('0->1', '1->0') if metric == 'port' and outcome == 'both' else (outcome,)
            count = channels if '{channel}' in owner else rows if '{row}' in site else 1
            for index in range(count):
                path = WRAPPER + '.' + owner.replace('{channel}', str(index))
                for direction in ports:
                    key = Bin(metric, path, site.replace('{row}', str(index)), direction, '' if detail == '-' else detail)
                    if key in rules:
                        raise ValueError(f'Duplicate review of {key}')
                    rules[key] = reason
    return rules, reasons


def assertion_results(directory):
    result = {}
    text = (directory / 'assertions/modinfo.txt').read_text()
    for owner, _, _, page in instances(text, lambda n: n == WRAPPER or n.startswith(WRAPPER + '.')):
        table = re.search(r'^Name\s+Attempts Real Successes Failures Incomplete\s*\n(.*?)(?:\n\s*\n|\Z)', page, re.M | re.S)
        if table:
            for row in table[1].splitlines():
                name, attempts, hits, failures, incomplete = row.split()
                path = owner + '.' + name
                if path in result:
                    raise ValueError(f'Duplicate assertion {path}')
                result[path] = tuple(map(int, (attempts, hits, failures, incomplete)))
    if not result or any(failures for _, _, failures, _ in result.values()):
        raise ValueError('Missing assertion results or failed assertions')
    return result


def assertion_coverage(assertions, channels):
    # Each implication below observes the same handshake as its hold checker.
    # A real success witnesses VALID with READY; a failure would expose a stall.
    custody = DUT + '.control.csr.crossing.'
    witnesses = {
        WRAPPER + '.register_request': 'nominal_register_credit',
        WRAPPER + '.register_response': 'reserved_register_response',
        custody + 'request_custody.unnamed$$_7': 'available_register_bank',
        custody + 'response_custody.unnamed$$_7': 'reserved_register_response',
        DUT + '.transport.response_crossing.custody.unnamed$$_8': 'owned_core_receipt',
    }
    expected = 33 + 12 * channels
    if len(assertions) != expected or any(attempts == 0 for attempts, _, _, _ in assertions.values()):
        raise ValueError('Missing assertion instances or clock samples')
    unhit = {path for path, (_, hits, _, _) in assertions.items() if hits == 0}
    if unhit != witnesses.keys():
        raise ValueError(f'Assertion stall review changed: {sorted(unhit ^ witnesses.keys())}')
    for witness in witnesses.values():
        if assertions[WRAPPER + '.' + witness][1] <= 0:
            raise ValueError(f'No nonvacuous check of {witness}')
    return {'measured': expected, 'nonvacuous': expected - len(unhit), 'stall_witnesses': witnesses}


def functional_coverage(directory, channels):
    text = (directory / 'functional.txt').read_text()
    groups = {}
    scopes = {}
    for match in re.finditer(r'^Summary for Group( Instance)? +([^\n]+)\s+^CATEGORY[^\n]*\n'
                             r'((?:(?:Variables|Crosses)[^\n]+\n)+)', text, re.M):
        name = match[2].strip()
        if not match[1]:
            group = name
            bucket = groups
            scopes[group] = {}
        else:
            bucket = scopes[group]
        if name in bucket:
            raise ValueError(f'Duplicate covergroup summary: {name}')
        total = hit = 0
        for line in match[3].splitlines():
            measured, missing, covered = map(int, line.split()[1:4])
            if measured <= 0 or covered + missing != measured:
                raise ValueError(f'Invalid functional bin counts: {name}')
            total += measured
            hit += covered
        bucket[name] = {'hit': hit, 'measured': total}
    pkg = 'pdma_vip_pkg::pdma_'
    expected = {
        'pdma_vip_top.control::maintenance_results': set(),
        pkg + 'execution_coverage::commands': {f'channel_{i}.command' for i in range(channels)},
        pkg + 'execution_coverage::segments': {f'channel_{i}.segments' for i in range(channels)},
        pkg + 'task_checker::irq_service': {f'uvm_test_top.env.device.channel_{i}' for i in range(channels)},
    }
    for scenario in ('completed_copies', 'error_events', 'scenarios'):
        expected[pkg + 'scenario_coverage::' + scenario] = {'pdma_vip_top.me.obj.' + scenario}
    if groups.keys() != expected.keys() or any(scopes[g].keys() != names for g, names in expected.items()):
        raise ValueError('Missing or unexpected PDMA covergroup or channel instance')
    # Compare each detailed group with the independent top table. An omitted
    # Crosses row must not turn partial input into an apparently complete run.
    header, _, _ = text.partition('\n\n')
    summary = {}
    for line in header.splitlines()[1:]:
        hit, total, *columns = line.split()
        summary[columns[-1]] = {'hit': int(hit), 'measured': int(total)}
    if groups != summary or any(s['measured'] != groups[g]['measured'] for g in scopes for s in scopes[g].values()):
        raise ValueError('Functional coverage bin totals disagree between tables')
    return {g: {**counts, 'instances': scopes[g]} for g, counts in groups.items()}


def review(report, snapshot):
    channels, digest, fingerprint, tests = bound_inputs(report, snapshot)
    data = inventory(report / 'dma', snapshot)
    rules, reasons = dispositions(channels, json.loads((snapshot / 'configuration.json').read_text())['rows'])
    assertions = assertion_results(report / 'dma')
    counts = data['counts']
    seen = set()
    for point in data['unhit']:
        key = Bin.from_point(point)
        if key not in rules:
            continue
        reason = rules[key]
        proof = reasons[reason]
        for name in proof.get('witnesses', []):
            index = re.search(r'\[(\d+)\]', point['owner'])
            path = WRAPPER + '.' + name.replace('{channel}', index[1] if index else '')
            if path not in assertions or assertions[path][1] == 0:
                raise ValueError(f'Missing assertion witness {path}')
        if key in seen:
            raise ValueError(f'Ambiguous raw bin {key}')
        point['waiver'] = reason
        seen.add(key)
        count = counts[point['metric']]
        count['waived'] = count.get('waived', 0) + 1
    if seen != rules.keys():
        raise ValueError(f'Reviewed bin no longer reported unhit: {next(iter(rules.keys() - seen))}')
    for count in counts.values():
        count['open'] = count['measured'] - count['hit'] - count.get('waived', 0)
    required = set(Path(__file__).with_name('tests.list').read_text().splitlines())
    data.update(snapshot=digest, merged_database=fingerprint, reasons=reasons, missing_tests=sorted(required - tests),
                assertions=assertion_coverage(assertions, channels),
                functional=functional_coverage(report / 'dma', channels))
    return data


def closed(result):
    counts = result['counts']
    functional = [scope for group in result['functional'].values() for scope in (group, *group['instances'].values())]
    return (not result['missing_tests']
            and all(values['open'] == 0 for metric, values in counts.items() if metric != 'internal_toggle')
            and all(scope['hit'] == scope['measured'] for scope in functional))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('--require-closure', action='store_true',
                        help='Fail for any open line, branch, condition, FSM or external toggle')
    args = parser.parse_args()
    result = review(args.report.resolve(), args.snapshot.resolve())
    json.dump(result, sys.stdout, indent=2)
    print()
    if args.require_closure and not closed(result):
        sys.exit(1)
