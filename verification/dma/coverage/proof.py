"""Bind a completed waiver proof to the hardware, its checks and the proof program."""
from hashlib import sha256
import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / 'tools/rtl-flow'))
from snapshot_sources import identity, write_filelist

TOP = 'pdma_rtl_DmaConfigured'


def read_command(snapshot):
    """Elaborate the masked RAM write loop even for a full-width burst row."""
    configuration = json.loads((snapshot / 'configuration.json').read_text())
    limit = max(4000, configuration['row_bits'] + 1)
    return (f'read_slang --compat vcs --allow-toplevel-iface-ports '
            f'--unroll-limit={limit} --top {TOP} -f sources.f')


def inputs(snapshot, program):
    sources = [HERE / (program + '.py'), Path(__file__), HERE.parents[2] / 'tools/rtl-flow/snapshot_sources.py']
    if program != 'register_credit':
        sources.append(HERE / 'induction.py')
    return {'hardware': identity(snapshot),
            'program': {p.name: sha256(p.read_bytes()).hexdigest() for p in sources}}


def core_path(snapshot, configuration):
    """Select the physical core instance in this immutable snapshot."""
    if 'register_ports' not in configuration:
        return 'dma'
    manifest = (snapshot / 'design.sha256').read_text().splitlines()
    if any(row.endswith('/dma/hardware.veryl') for row in manifest):
        return 'dma.hardware'
    return 'dma.core'


def transfer_counters(core, window, channels):
    """Keep each counter's actual flip-flops, including the old packed implementation."""
    if core == 'dma.core':
        return [window + f'pending[{c}].transfers.level' for c in range(channels)]
    return [window + 'debt']


def register_ports(configuration):
    """Pair each configured register clock with its frontend and response mailbox."""
    if 'register_ports' not in configuration:
        return [('reg', 'dma.frontend.', 'dma.control.csr.crossing.responses.')]
    count = configuration['register_ports']
    if count == 1:
        ports = [('reg', 'config_port')]
    elif count == 2:
        ports = [('work', 'work_port'), ('admin', 'admin_port')]
    else:
        raise ValueError(f'Unexpected register port count {count}')
    return [(clock, f'dma.{port}.frontend.', f'dma.{port}.crossing.responses.')
            for clock, port in ports]


def complete(output, binding, results):
    (output / 'result.json').write_text(json.dumps({**binding, 'checks': results}, indent=2) + '\n')


def content_digest(checks):
    return sha256(json.dumps(checks, sort_keys=True, separators=(',', ':')).encode()).hexdigest()
