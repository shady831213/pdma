"""Extract a single-clock transition from emitted DMA RTL and check independent SMT queries."""
from concurrent.futures import ProcessPoolExecutor
from functools import lru_cache
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess

from pyosys import libyosys as yosys
import z3


TOP = 'pdma_rtl_DmaConfigured'


def open_snapshot(args):
    snapshot, output = args.snapshot.resolve(), args.output.resolve()
    subprocess.run(['sha256sum', '--check', '--status', 'snapshot.sha256'], cwd=snapshot, check=True)
    configuration = json.loads((snapshot / 'configuration.json').read_text())
    if configuration['channels'] not in (2, 8) or args.jobs < 1:
        raise ValueError('Select a reviewed two- or eight-channel snapshot and a positive job count')
    output.mkdir(parents=True)
    return snapshot, output, configuration


def transition(snapshot, output, clock_name, state, observed, memory=None):
    os.chdir(snapshot)
    design = yosys.Design()
    yosys.run_pass(f'read_slang --compat vcs --allow-toplevel-iface-ports --top {TOP} -f sources.f', design)
    os.chdir(output)
    yosys.run_pass('proc', design)
    if memory:
        yosys.run_pass('memory_map m:' + memory, design)
    yosys.run_pass('write_json design.json', design)
    graph = json.loads(Path('design.json').read_text())['modules'][TOP]
    Path('design.json').unlink()
    wires, cells = graph['netnames'], graph['cells']
    # Keep the implementing flip-flops and all combinational logic feeding them.
    # Other state is unconstrained. A proof on this larger state space still
    # applies to the original RTL. A counterexample needs further examination.
    flops = {name: set(cell['connections']['Q']) for name, cell in cells.items() if 'dff' in cell['type']}
    retained = set()
    for name in state:
        bits = set(wires[name]['bits'])
        drivers = {cell for cell, driven in flops.items() if bits & driven}
        if not drivers or set.union(*(flops[cell] for cell in drivers)) != bits:
            raise ValueError(f'Could not isolate all state bits of {name}')
        retained.update(drivers)
    buffers = {tuple(cell['connections']['Y']): tuple(cell['connections']['A'])
               for cell in cells.values() if cell['type'] == '$buf'}

    def clock(bits):
        signal = tuple(bits)
        while signal in buffers:
            signal = buffers[signal]
        return signal

    if {clock(cells[name]['connections']['CLK']) for name in retained} != {clock(wires[clock_name]['bits'])}:
        raise ValueError(f'Retained flip-flops must use {clock_name}')
    keep = state + observed
    for command in ('setattr -set keep 1 ' + ' '.join('w:' + name for name in keep),
                    'select -set retained ' + ' '.join('c:' + name for name in retained),
                    'cutpoint t:$*dff* @retained %d', 'cutpoint t:$*latch* t:$memrd*',
                    'opt_expr -keepdc', 'opt_clean', 'async2sync', 'dffunmap', 'opt_clean',
                    'setundef -undriven -anyseq', 'write_smt2 -stbv -wires transition.smt2'):
        yosys.run_pass(command, design)
    return {name: len(wires[name]['bits']) for name in keep}


@lru_cache(maxsize=1)
def solver_model(path):
    return path.read_text() + f'\n(declare-const a |{TOP}_s|)\n(declare-const b |{TOP}_s|)\n'


def verify(query):
    model_file, label, assumptions, expected = query
    solver = z3.SolverFor('QF_BV')
    solver.set(timeout=300000)
    solver.from_string(solver_model(model_file) + '\n'.join(f'(assert {term})' for term in assumptions))
    verdict = str(solver.check())
    print(label, verdict, flush=True)
    if verdict != expected:
        raise ValueError(f'{label}: expected {expected}, got {verdict}')
    return label, verdict


def check_queries(snapshot, output, queries, jobs):
    model = output / 'transition.smt2'
    with ProcessPoolExecutor(max_workers=jobs) as pool:
        results = dict(pool.map(verify, ((model, *query) for query in queries)))
    if not results or len(results) != len(queries):
        raise ValueError('Empty proof or duplicate query name')
    digest = sha256((snapshot / 'snapshot.sha256').read_bytes()).hexdigest()
    (output / 'result.json').write_text(json.dumps({'snapshot': digest, 'checks': results}, indent=2) + '\n')
