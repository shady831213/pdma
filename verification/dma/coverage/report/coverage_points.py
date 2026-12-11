"""Write the raw DMA line, branch, condition, FSM and boundary toggle holes as JSON."""
import argparse
from collections import Counter
from dataclasses import asdict, dataclass
import json
from pathlib import Path
import re
import sys


sys.path.insert(0, str(Path(__file__).resolve().parents[4] / 'tools/rtl-flow'))
from snapshot_sources import sources


DUT = 'pdma_vip_top.dut.integration.dma'
WRAPPER = 'pdma_vip_top.dut'
AXI = {WRAPPER + '.' + port for port in ('cfg', 'admin_cfg', 'memory')}


@dataclass(frozen=True)
class Point:
    metric: str
    owner: str
    site: str
    outcome: str
    detail: str = ''
    source: str = ''


def instances(report, in_scope):
    """URG elides single-instance details and refers back to the module page."""
    blocks = iter(re.split(r'^Module( Instance)? : (\S+)\s*$', report, flags=re.M)[1:])
    for kind, name, body in zip(blocks, blocks, blocks, strict=True):
        if not kind:
            module, module_page = name, body
        elif in_scope(name):
            same = 'the coverage report is the same as for the module' in body
            yield name, module, module_page, module_page if same else body


def misses(table):
    for line in table.splitlines():
        if line.rstrip().endswith('Not Covered'):
            yield ' '.join(line.rsplit('Not Covered', 1)[0].split())


def logic(directory, snapshot):
    files = {file.name: file for file in sources(snapshot) if isinstance(file, Path)}
    text = (directory / 'logic-holes/modinfo.txt').read_text()
    for owner, module, module_page, page in instances(text, lambda n: n == DUT or n.startswith(DUT + '.')):
        source = re.search(r'Source File\(s\) :\s*\n[ \t]*([^\r\n]+)', module_page)
        if source is None:
            raise ValueError(f'Missing source for {module}')
        path = files.get(Path(source[1].strip()).name)
        if path is None:
            raise ValueError(f'{module} does not belong to the selected snapshot')
        lines = path.read_text().splitlines()
        start = next(i for i, s in enumerate(lines, 1) if re.match(r'^module '+re.escape(module)+r'\b', s))
        parts = iter(re.split(r'^(Line|Branch|Cond|FSM) Coverage for (?:Instance|Module) : [^\n]+\n', page, flags=re.M)[1:])
        for metric, body in zip(parts, parts, strict=True):
            if metric == 'Line':
                for num, hit, total, code in re.findall(r'^(\d+)\s+(\d+)/(\d+)\s+==>\s*(.*)$', body, re.M):
                    if (hit, total) != ('0', '1'):
                        raise ValueError(f'Ambiguous line at {owner} {num}')
                    yield Point('line', owner, str(int(num)-start), 'miss', code.strip(), f'{path.name}:{num}')
            elif metric == 'Branch':
                sites = [int(n) for n,t,h in re.findall(r'^(?:IF|CASE|TERNARY|DOWHILE|FOR|WHILE)\s+(\d+)\s+(\d+)\s+(\d+)\s+[\d.]+', body, re.M) if t != h]
                tables = re.findall(r'(?:Branches|Cases):\s*\n(.*?)(?:\n\s*\n|\Z)', body, re.S)
                occurrences = Counter()
                for num, table in zip(sites, tables, strict=True):
                    for row in misses(table):
                        # A generated loop can repeat the same branch table in
                        # one native instance. Retain each reported outcome.
                        occurrences[num, row] += 1
                        site = str(num-start)
                        if occurrences[num, row] > 1:
                            site += f'#{occurrences[num, row]}'
                        yield Point('branch', owner, site, row, lines[num-1].strip(), f'{path.name}:{num}')
            elif metric == 'Cond':
                occurrences = Counter()
                terms = iter(re.split(r'^ LINE\s+(\d+)\s*\n', body, flags=re.M)[1:])
                for num, group in zip(terms, terms, strict=True):
                    expression = []
                    for line in group.splitlines():
                        if 'Status' in line:
                            break
                        if line.strip() != 'Number  Term' and not re.fullmatch(r'[-\d\s]+', line):
                            expression.append(line.strip())
                    description = ' '.join(' '.join(expression).split())
                    # A generated ternary can contain the same width predicate in
                    # both arms. Preserve both URG tables even at the same site.
                    occurrences[num, description] += 1
                    ordinal = occurrences[num, description]
                    if ordinal > 1:
                        description += f' [occurrence {ordinal}]'
                    for row in misses(group):
                        yield Point('condition', owner, str(int(num)-start), row, description, f'{path.name}:{num}')


def machines(directory):
    text = (directory / 'fsm/modinfo.txt').read_text()
    for owner, _, _, page in instances(text, lambda n: n == DUT or n.startswith(DUT + '.')):
        blocks = iter(re.split(r'^Summary for FSM :: (\S+)[ \t]*\n', page, flags=re.M)[1:])
        for machine, table in zip(blocks, blocks, strict=True):
            for edge in re.findall(r'^\s*(\S+->\S+)\s+\d+\s+Not Covered\s*$', table, re.M):
                yield Point('fsm', owner, machine, edge)


def port_bits(directory):
    for label, scope in [('top-ports', {DUT}), ('bus-ports', AXI)]:
        for owner, _, _, page in instances((directory / label / 'modinfo.txt').read_text(), scope.__contains__):
            for signal, down, up in re.findall(r'^(\S+)\s+(?:No|Yes)\s+(Yes|No)\s+(Yes|No)(?:\s+(?:INPUT|OUTPUT))?[ \t]*$', page, re.M):
                part = re.fullmatch(r'([^\[]+)(?:\[(\d+)(?::(\d+))?\])?', signal)
                name, hi, lo = part.groups()
                for bit in range(int(lo or hi or 0), int(hi or 0)+1):
                    for direction, value in [('1->0', down), ('0->1', up)]:
                        if value == 'No':
                            yield Point('port', owner, name, direction, str(bit))


def raw_totals(directory):
    lines = (directory / 'rtl/hierarchy.txt').read_text().splitlines()
    row, = [s for s in lines if s.split()[-1:] == ['dma']]
    ratios = [tuple(map(int, r)) for r in re.findall(r'(\d+)/(\d+)', row)]
    result = dict(zip(('line','condition','internal_toggle','fsm','branch'), ratios, strict=True))
    port = (directory / 'external-ports.txt').read_text().splitlines()[-1]
    result['port'] = tuple(map(int, port.split()[1].split('/')))
    return result


def inventory(directory, snapshot):
    totals = raw_totals(directory)
    holes = [*logic(directory, snapshot), *machines(directory), *port_bits(directory)]
    counts = Counter(point.metric for point in holes)
    for metric, (hits, measured) in totals.items():
        if metric != 'internal_toggle' and measured - hits != counts[metric]:
            raise ValueError(f'{metric}: parsed {counts[metric]} holes, expected {measured-hits}')
    return {'counts': {key: {'hit': hits, 'measured': total} for key, (hits, total) in totals.items()},
            'unhit': [asdict(point) for point in holes]}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path, help='Completed coverage.sh report directory')
    parser.add_argument('snapshot', type=Path, help='Immutable RTL snapshot used for this report')
    args = parser.parse_args()
    json.dump(inventory(args.report / 'dma', args.snapshot), sys.stdout, indent=2)
    print()
