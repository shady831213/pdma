"""Resolve a DMA elaboration profile once for RTL, testbench and implementation.

This selects native Veryl types. It does not rewrite emitted RTL or duplicate the
source tree. Physical feasibility is qualified per profile, not implied by legality.
"""
import argparse
import json
import os
from pathlib import Path
import re
import shutil

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10
    tomllib = None

ROOT = Path(__file__).resolve().parents[2]
TOPS = {(axi, ports): f'../integration/dma/axi{axi}' + ('_managed' if ports == 2 else '')
        for axi in (4, 5) for ports in (1, 2)}


def default_manifest():
    source = (ROOT / 'rtl/Veryl.toml').read_text()
    if tomllib is not None:
        return tomllib.loads(source)
    import tomlkit
    return tomlkit.loads(source).unwrap()


def top_configuration(sources):
    if not isinstance(sources, list) or not all(isinstance(root, str) for root in sources):
        raise ValueError('build.sources must be an array of paths')
    rtl = ROOT / 'rtl'
    tops = {(rtl / path).resolve(): version for version, path in TOPS.items()}
    paths = [(rtl / root).resolve() for root in sources]
    versions = [tops[path] for path in paths if path in tops]
    if len(versions) != 1:
        raise ValueError('build.sources must select exactly one AXI top')
    return versions[0]


def inputs(value):
    if not isinstance(value, dict):
        raise ValueError('profile must be a JSON object of independent inputs')
    return value.copy()


def resolve(overrides=None):
    native = default_manifest()
    values = native['properties'].copy()
    values['memory_axi_version'], values['register_ports'] = top_configuration(native['build']['sources'])
    overrides = inputs({} if overrides is None else overrides)
    if set(overrides) - set(values):
        raise ValueError('only independent profile inputs may be configured')
    values.update(overrides)
    atomic_features = ('atomic32', 'atomic64')
    for key in atomic_features:
        if type(values[key]) is not int or values[key] not in (0, 1):
            raise ValueError(f'{key} must be 0 or 1')
        if values[key] and values['memory_axi_version'] != 5:
            raise ValueError(f'native {key} requires an AXI5 memory port')
    if any(type(v) is not int or v <= 0 for k, v in values.items() if k not in atomic_features):
        raise ValueError('profile inputs must be positive integers')
    if not 1 <= values['channels'] <= 8:
        raise ValueError('channels must be in 1..8')
    if values['register_ports'] not in (1, 2):
        raise ValueError('register_ports must be 1 (direct) or 2 (work and admin)')
    if values['register_bits'] not in (32, 64):
        raise ValueError('register_bits must be 32 or 64')
    if values['memory_axi_version'] not in (4, 5):
        raise ValueError('memory_axi_version must be 4 or 5')
    if values['memory_bits'] not in (32, 64, 128, 256, 512):
        raise ValueError('memory_bits must be 32, 64, 128, 256 or 512')
    for key in ('request_depth', 'receipt_depth'):
        n = values[key]
        # The pinned my_common_cell AsyncQueue implementation/constraint contract
        # requires this bound even if a smaller queue simulates successfully.
        if n < 4 or n & (n - 1):
            raise ValueError(f'{key} must be a power of two, at least four')
    if not 1 <= values['burst_beats'] <= 256:
        raise ValueError('burst_beats must be in 1..256')
    values['memory_bytes'] = values['memory_bits'] // 8
    values['register_bytes'] = values['register_bits'] // 8
    values['burst_bytes'] = values['memory_bytes'] * values['burst_beats']
    if values['burst_bytes'] < 8:
        raise ValueError('a retained burst must hold one Fence64 value')
    if values['atomic64'] and values['burst_bytes'] < 16:
        raise ValueError('an Atomic64 request must hold both CompareExchange operands')
    values['rows'] = values['channels'] * values['slots']
    values['row_bits'] = values['burst_bytes'] * 8
    values['slot_bits'] = (values['slots'] + 1).bit_length()
    values['id_bits'] = (2*values['channels'] - 1).bit_length()
    if max(values.values()) >= 2**31:
        raise ValueError('profile exceeds RTL integer geometry')
    return values


def selected(path=None):
    overrides = inputs(json.loads(Path(path).read_text())) if path else {}
    if 'PDMA_CHANNEL_COUNT' in os.environ:
        count = os.environ['PDMA_CHANNEL_COUNT']
        if not re.fullmatch('[1-8]', count):
            raise ValueError('PDMA_CHANNEL_COUNT must be in 1..8')
        overrides['channels'] = int(count)
    return resolve(overrides)


def tcl(values):
    return 'return [dict create ' + ' '.join(f'{k} {v}' for k, v in values.items()) + ']\n'


def project(destination, values):
    import tomlkit

    rtl = ROOT / 'rtl'
    native = tomlkit.loads((rtl / 'Veryl.toml').read_text())
    roots = native['build']['sources']
    default_top = (rtl / TOPS[top_configuration(roots)]).resolve()
    selected_top = (rtl / TOPS[values['memory_axi_version'], values['register_ports']]).resolve()
    paths = [(rtl / root).resolve() for root in roots]
    native['build']['sources'] = [str(selected_top if path == default_top else path) for path in paths]
    for key in native['properties']:
        native['properties'][key] = values[key]
    destination.mkdir(parents=True, exist_ok=False)
    (destination / 'Veryl.toml').write_text(tomlkit.dumps(native))
    shutil.copyfile(ROOT / 'rtl/Veryl.lock', destination / 'Veryl.lock')
    (destination / 'configuration.json').write_text(json.dumps(values, indent=2) + '\n')
    (destination / 'configuration.tcl').write_text(tcl(values))
    defines = {'ATOMIC32': 'atomic32', 'ATOMIC64': 'atomic64', 'CHANNEL_COUNT': 'channels', 'REGISTER_BITS': 'register_bits', 'MEMORY_BITS': 'memory_bits',
               'BURST_BEATS': 'burst_beats', 'COPY_SLOTS': 'slots', 'ID_BITS': 'id_bits', 'SLOT_BITS': 'slot_bits',
               'READ_OUTSTANDING': 'read_outstanding', 'WRITE_OUTSTANDING': 'write_outstanding'}
    (destination / 'configuration.svh').write_text('`ifndef PDMA_CONFIGURATION_SVH\n`define PDMA_CONFIGURATION_SVH\n'
        + ('`define PDMA_SPLIT_CFG\n' if values['register_ports'] == 2 else '')
        + ''.join(f'`define PDMA_{k} {values[v]}\n' for k, v in defines.items()) + '`endif\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--profile', type=Path)
    parser.add_argument('--project', type=Path)
    parser.add_argument('--tcl', action='store_true')
    args = parser.parse_args()
    try:
        values = selected(args.profile)
        if args.project:
            project(args.project, values)
        else:
            print(' '.join(f'{k} {v}' for k, v in values.items()) if args.tcl else json.dumps(values, indent=2))
    except (ValueError, OSError) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
