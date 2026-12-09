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
from coverage_inputs import build_digests, merged_runs, verify_testbench
import report_sources

from qualification import campaign, identity, proofs


REVIEWS = Path(__file__).resolve().parents[1]
# Compiler-only updates retained identical SV. Native source tops have new SV coordinates.
NATIVE_TOP = {
    2: '2ba771205065e93078057922aba010638e871bc2cbca761889c7663ccc3317c0',
    8: 'f62ce66aa2461a6b046eb2fc165c621afc948340a2f360bab4ed6b4419bd6423',
}
HARDWARE = {
    2: {
        NATIVE_TOP[2],
        '6e6fe48dbe89c3ac66709b58f08aaf9e13568ae4f05483bfe9218cdc5ce518fb',
        'f96ea122fb931a707db7b00e324f9bd89369a7d441cdef07d1e2f08ee4bc0bcf',
    },
    8: {
        NATIVE_TOP[8],
        '964d894f23fbeeb4ab489ac8b02e620b1135e08aeb8e7caa7083f326a552cb01',
        'b2de56276f3655506ceb09109a927ecd0e44d482216526494bc414caf18b270d',
    },
}


def bound_inputs(report, snapshot, *, verify_logs=False):
    build, database, pairs = merged_runs(report, verify_logs=verify_logs)
    subprocess.run(['sha256sum', '--check', '--status', 'snapshot.sha256'], cwd=snapshot, check=True)
    channels = json.loads((snapshot / 'configuration.json').read_text())['channels']
    if (snapshot / 'simulation-only.json').exists():
        raise ValueError('Simulation-only snapshot cannot qualify production coverage')
    hardware = identity(snapshot)
    if hardware not in HARDWARE.get(channels, ()):
        raise ValueError('RTL snapshot requires a new coverage review')
    records = build_digests(build)
    binding = build / 'hardware.txt'
    if ('hardware.txt' not in records or sha256(binding.read_bytes()).hexdigest() != records['hardware.txt']
            or binding.read_text().strip() != hardware):
        raise ValueError('Coverage executable and reviewed snapshot do not match')
    verify_testbench(build, records)
    return channels, hardware, database, build, pairs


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


def dispositions(channels, rows, *, native_top=False):
    reasons = json.loads((REVIEWS / 'reasons.json').read_text())
    root = Path(__file__).resolve().parents[4]
    anchors = {}
    for name, review in reasons.items():
        if not review.get('reason', '').strip() or not review.get('evidence', '').strip():
            raise ValueError(f'Missing rationale or evidence for {name}')
        for reference in review['evidence'].split('; '):
            filename, _, anchor = reference.partition('#')
            source = (root / filename).resolve()
            if not source.is_relative_to(root) or not source.is_file():
                raise ValueError(f'Missing repository evidence for {name}: {reference}')
            if anchor:
                if source not in anchors:
                    headings = re.findall(r'^#{1,6} (.+)$', source.read_text(), re.M)
                    anchors[source] = {re.sub(r'[^\w -]', '', title.lower()).replace(' ', '-') for title in headings}
                if anchor not in anchors[source]:
                    raise ValueError(f'Missing waiver evidence section for {name}: {reference}')
    rules = {}
    with (REVIEWS / 'points.tsv').open() as stream:
        table = csv.reader(stream, delimiter='\t')
        if next(table) != 'profiles reason metric owner site outcome detail'.split():
            raise ValueError('Unexpected coverage review columns')
        for profiles, reason, metric, owner, site, outcome, detail in table:
            if str(channels) not in profiles.split(','):
                continue
            # A changed SV location or expression has one exact spelling per layout.
            # Choose using the reviewed snapshot, never by trying both against a hole.
            coordinate = -1 if native_top else 0
            site = site.split(' => ')[coordinate]
            detail = detail.split(' => ')[coordinate]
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


def review(report, snapshot, *, qualification=None):
    channels, digest, fingerprint, build, runs = bound_inputs(report, snapshot, verify_logs=qualification is not None)
    report_sources.verify(report / 'dma', fingerprint, [*report_sources.DMA_PAGES, report_sources.ASSERTIONS, report_sources.FSM])
    tests = {name for name, _ in runs}
    data = inventory(report / 'dma', snapshot)
    rows = json.loads((snapshot / 'configuration.json').read_text())['rows']
    rules, reasons = dispositions(channels, rows, native_top=digest == NATIVE_TOP[channels])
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
    required = set((Path(__file__).resolve().parents[2] / 'plans/dut.list').read_text().splitlines())
    data.update(snapshot=digest, merged_database=fingerprint, reasons=reasons, missing_tests=sorted(required - tests),
                assertions=assertion_coverage(assertions, channels),
                functional=functional_coverage(report / 'dma', channels))
    if qualification is not None:
        plan, controls, proof_directory = qualification
        data['campaign'] = campaign(plan, controls, build, runs)
        active_reasons = {name: reasons[name] for name in set(rules.values())}
        data['waiver_proofs'] = proofs(proof_directory, snapshot, active_reasons, channels)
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
    parser.add_argument('--plan', type=Path, help='Predeclared TEST SEED rows (default: report plan.txt)')
    parser.add_argument('--controls', type=Path, help='Regression directory containing the checker rejection runs')
    parser.add_argument('--proofs', type=Path, help='Directory containing each waiver program/result.json')
    args = parser.parse_args()
    qualification = None
    if args.require_closure:
        controls = args.controls or Path((args.report / 'regression-root.txt').read_text().strip())
        qualification = (args.plan or args.report / 'plan.txt', controls, args.proofs or args.report / 'proofs')
    result = review(args.report.resolve(), args.snapshot.resolve(), qualification=qualification)
    json.dump(result, sys.stdout, indent=2)
    print()
    if args.require_closure and not closed(result):
        sys.exit(1)
