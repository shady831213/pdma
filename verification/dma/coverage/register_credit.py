"""Prove the nominal register-bank response credit on an emitted DMA snapshot."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess

import pyosys
from pyosys import libyosys as yosys


def net(module, name):
    wire = module.wire('\\' + name)
    if wire is None:
        raise ValueError(f'Missing RTL signal {name}')
    return yosys.SigSpec(wire)


def release_reset(module, domain):
    # Both resets start asserted. Each can release on any local rising edge
    # and stays released for this power-on interval. Either clock may stop.
    reset = module.wire('\\' + domain + '_rst_n')
    reset.port_input = False
    reset.port_id = 0
    reset.attributes['\\init'] = yosys.Const(0, 1)
    request = module.addWire('\\release_' + domain)
    request.port_input = True
    held = yosys.SigSpec(reset)
    released = module.Or('$release_' + domain, held, yosys.SigSpec(request))
    module.addDff('$reset_' + domain, net(module, domain + '_clk'), released, held)


def write_model(snapshot, output, witness):
    design = yosys.Design()
    # sources.f belongs to the immutable snapshot and may use relative names.
    os.chdir(snapshot)
    yosys.run_pass('read_slang --compat vcs --allow-toplevel-iface-ports '
                   '--top pdma_rtl_DmaConfigured -f sources.f', design)
    yosys.run_pass('proc', design)
    module = design.top_module()
    source = 'dma.control.csr.crossing.responses.'
    valid = net(module, source + 'is_valid')
    ready = net(module, source + 'os_ready')
    if witness:
        # This toggle resets to zero. A transfer with the toggle set requires
        # an earlier response and a second credit.
        handshake = module.And('$accepted', valid, ready)
        observed = module.And('$second_response', handshake, net(module, source + 'g_src_side.state'))
    else:
        observed = module.And('$stalled_response', valid, module.Not('$unavailable', ready))
    for wire in module.selected_wires():
        if wire.port_output:
            wire.port_output = False
            wire.port_id = 0
    result = module.addWire('\\observation')
    result.port_output = True
    module.fixup_ports()
    module.connect(yosys.SigSpec(result), observed)
    for command in ('setattr -unset keep', 'setattr -mod -unset keep', 'opt -full', 'opt_clean -purge'):
        yosys.run_pass(command, design)

    groups = 0
    for cell in module.selected_cells():
        kind = cell.type.str()
        if kind in ('$adff', '$adffe'):
            q = cell.getPort('\\Q')
            if not q.is_wire():
                raise ValueError('Expected a complete resettable register')
            q.as_wire().attributes['\\init'] = cell.getParam('\\ARST_VALUE')
            groups += 1
        elif 'ff' in kind or 'latch' in kind:
            raise ValueError(f'Unreviewed state in the credit cone: {kind}')
    if not groups:
        raise ValueError('Empty register credit cone')
    for domain in ('reg', 'core'):
        release_reset(module, domain)
    module.fixup_ports()
    os.chdir(output)
    # clk2fflogic preserves independent clock edges. Treating the whole design
    # as a single synchronous transition would change the mailbox protocol.
    for command in ('clk2fflogic', 'opt -full', 'techmap', 'opt -full', 'aigmap',
                    'opt_clean -purge', 'write_aiger -zinit -symbols credit.aig'):
        yosys.run_pass(command, design)
    return groups


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('output', type=Path, help='New evidence directory')
    parser.add_argument('--abc', type=Path, default=Path(pyosys.__file__).with_name('yosys-abc'))
    args = parser.parse_args()
    snapshot, output, abc = (path.resolve() for path in (args.snapshot, args.output, args.abc))
    subprocess.run(['sha256sum', '--check', '--status', 'snapshot.sha256'], cwd=snapshot, check=True)
    output.mkdir(parents=True)
    evidence = {'snapshot': sha256((snapshot / 'snapshot.sha256').read_bytes()).hexdigest()}
    for name, witness in [('stall', False), ('second-transfer', True)]:
        directory = output / name
        directory.mkdir()
        groups = write_model(snapshot, directory, witness)
        result = subprocess.run([abc, '-c', 'read_aiger credit.aig; print_stats; pdr -T 120'],
                                cwd=directory, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, check=True)
        (directory / 'proof.txt').write_text(result.stdout)
        expected = 'was asserted in frame' if witness else 'Property proved.'
        if expected not in result.stdout:
            raise ValueError(f'Inconclusive or failed {name} check')
        evidence[name] = {'async_reset_register_groups': groups,
                          'verdict': 'reachable' if witness else 'unreachable'}
    (output / 'result.json').write_text(json.dumps(evidence, indent=2) + '\n')


if __name__ == '__main__':
    main()
