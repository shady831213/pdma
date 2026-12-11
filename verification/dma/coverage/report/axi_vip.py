"""Select PDMA protocol bins from the VIP monitor instance pages in a native group report."""
from collections import defaultdict
import re


PREFIX = 'svt_axi_uvm_pkg::svt_axi_port_monitor_def_cov_callback::'
READ = 'trans_meta_axi_read'
WRITE = 'trans_meta_axi_write'
STROBE = 'trans_cross_axi_write_strobes'
INTERLEAVE = 'trans_cross_axi_read_interleaving_depth'
INTERVALS = ('trans_axi_read_handshake_delay', 'trans_axi_write_handshake_delay')


def port_instances(config):
    ports = {'memory': 'memory_bus.slave[0]'}
    if 'register_ports' not in config:
        ports['register'] = 'host_bus.master[0]'
    else:
        ports['register'] = 'work_port.bus.master[0]'
        if config['register_ports'] == 2:
            ports['admin'] = 'admin_port.bus.master[0]'
    return ports


def goals(config):
    """Select wire-relevant behaviors independently of which bins happened to hit."""
    for port in port_instances(config):
        for bus in ('AW', 'W', 'B', 'AR', 'R'):
            group = READ if bus in ('AR', 'R') else WRITE
            for first, second in [('VALID', 'READY'), ('READY', 'VALID')]:
                point = f'{bus}{first}_before_{bus}{second}'
                yield port, group, point, point.lower()
        for point in ('AWVALID_before_WVALID', 'WVALID_before_AWVALID'):
            yield port, WRITE, point, point.lower()

    width = config['register_bits']
    registers = [port for port in port_instances(config) if port != 'memory']
    for port in registers:
        for bus, group in [('B', WRITE), ('R', READ)]:
            point = f'{bus}VALID_to_{bus}READY_Delay'
            for delay in ('min', 'mid', 'max'):
                yield port, group, point, f'{point.lower()}_{delay}'

        for pattern in ('all_ones', 'all_zeroes', 'all_zero_one_data_width', 'all_one_zero_data_width'):
            yield port, STROBE, 'wstrb', f'wstrb_{pattern}_{width}'
    for bits in (8, config['memory_bits']):
        yield 'memory', STROBE, 'wstrb', f'wstrb_all_ones_{bits}'

    for direction, addr, resp in [('read', 'ar', 'rresp'), ('write', 'aw', 'bresp')]:
        for port in registers:
            for code in ('okay_resp', 'slverr_resp', 'decerr_resp'):
                yield port, f'trans_cross_axi_atomictype_{resp}', resp, code
        point = f'axi4_{addr}burst_{addr}len_{resp}'
        group = f'trans_cross_{point}'
        max_beats = min(config['burst_beats'], 4096 // (config['memory_bits'] // 8))
        for length in range(1, max_beats + 1):
            yield 'memory', group, point, f'{direction}_xact incr_burst burst_length_{length:03x} okay_resp'
        for error in ('slverr_resp', 'decerr_resp'):
            yield 'memory', group, point, f'{direction}_xact incr_burst * {error}'

    widths = [w for w in (32, 64) if config[f'atomic{w}']]
    for size in sorted({min(w, config['memory_bits']) for w in widths}):
        point = 'atomic_noncomp_awburst_awsize'
        for op in ('store_add', 'store_clr', 'store_eor', 'store_set', 'swap'):
            kind = op.split('_')[0]
            yield 'memory', f'trans_cross_{point}', point, f'atomic_{kind}_xact atomic_{op} incr_burst burst_size_{size}bit'
    for size in sorted({min(2*w, config['memory_bits']) for w in widths}):
        point = 'atomic_comp_awburst_awsize'
        for burst in ('incr', 'wrap'):
            yield 'memory', f'trans_cross_{point}', point, f'atomic_compare_xact atomic_compare {burst}_burst burst_size_{size}bit'

    for direction, id_name in [('read', 'arid'), ('write', 'awid')]:
        # Writes carry the execution ID. Fetch and execution have distinct
        # read IDs even on a one-channel DMA.
        if config[direction + '_outstanding'] < 2:
            continue
        if config['slots'] > 1:
            point = f'{direction}_outstanding_xacts_with_same_{id_name}'
            yield 'memory', 'trans_axi_num_outstanding_xacts_with_same_' + id_name, point, point + '_2'
        if direction == 'write' and config['channels'] < 2:
            continue
        point = f'{direction}_outstanding_xacts_with_diff_{id_name}'
        yield 'memory', 'trans_axi_num_outstanding_xacts_with_diff_' + id_name, point, point + '_2'
        yield 'memory', f'trans_cross_axi_ooo_{direction}_response_depth', f'ooo_{direction}_response_depth', 'ooo_depth_1'


def instance_bins(text, groups, ports):
    """Keep each instance/shape's raw COUNT and AT LEAST; ignore merged group pages."""
    bins = defaultdict(list)
    sections = iter(re.split(r'^(Group(?: Instance)?) : ([^\n]+)\n', text, flags=re.M)[1:])
    group = None
    for kind, label, body in zip(sections, sections, sections, strict=True):
        label = label.strip()
        if kind == 'Group':
            group = label.removeprefix(PREFIX).split('::SHAPE', 1)[0] if label.startswith(PREFIX) else None
            continue
        if group not in groups:
            continue
        for port, instance in ports.items():
            if label != f'uvm_test_top.env.{instance}_{group}':
                continue
            for point, table in re.findall(r'^User Defined Bins for (\w+)[ \t]*\n(.*?)(?=^[-=]{8,}|\Z)',
                                           body, re.M | re.S):
                for name, count, goal in re.findall(r'^(\w+)[ \t]+(\d+)[ \t]+(\d+)(?:[ \t]+\d+)?[ \t]*$',
                                                    table, re.M):
                    if int(goal) <= 0:
                        raise ValueError(f'Invalid threshold for {port}/{group}/{point}/{name}')
                    bins[port, group, point, name].append((int(count), int(goal)))
            for point, table in re.findall(
                    r'^Automatically Generated Cross Bins for (\w+)[ \t]*\n(.*?)(?=^[-=]{8,}|\Z)', body, re.M | re.S):
                # URG also prints compressed Cartesian holes. Only concrete
                # four-component rows under Covered bins supply positive evidence.
                covered = re.search(r'^Covered bins[ \t]*\n\s*[^\n]+ COUNT[ \t]+AT LEAST[ \t]*\n'
                                    r'((?:[^\n]+(?:\n|\Z))+)', table, re.M)
                if covered is None:
                    continue
                for row in covered[1].splitlines():
                    cols = row.split()
                    if len(cols) == 6 and cols[-2].isdigit() and cols[-1].isdigit():
                        name = ' '.join(cols[:-2])
                        count, threshold = map(int, cols[-2:])
                        if threshold <= 0:
                            raise ValueError(f'Invalid cross threshold for {port}/{group}/{point}/{name}')
                        bins[port, group, point, name].append((count, threshold))
    return bins


def report_bins(text, config):
    selected = list(goals(config))
    bins = instance_bins(text, {k[1] for k in selected} | set(INTERVALS) | {INTERLEAVE}, port_instances(config))

    def item(key):
        port, group, point, name = key
        shapes = []
        if ' * ' in name:
            direction, burst, _, code = name.split()
            pattern = re.compile(rf'{direction} {burst} burst_length_[0-9a-f]{{3}} {code}')
            for row, observations in bins.items():
                if row[:3] == key[:3] and pattern.fullmatch(row[3]):
                    shapes.extend(dict(count=n, at_least=t, row=row[3]) for n, t in observations)
        else:
            shapes = [dict(count=n, at_least=t) for n, t in bins.get(key, [])]
        return dict(port=port, group=group, point=point, bin=name, shapes=shapes,
                    hit=any(s['count'] >= s['at_least'] for s in shapes))

    timing = {}
    for port in port_instances(config):
        timing[port] = {}
        for group in INTERVALS:
            measured = [item(k) for k in bins if k[:2] == (port, group)]
            timing[port][group] = {'hit': sum(x['hit'] for x in measured), 'measured': len(measured),
                                   'unhit': sorted(x['bin'] for x in measured if not x['hit'])}
    depth = [item(('memory', INTERLEAVE, 'read_data_interleave', f'read_data_interleave_size_{i}')) for i in range(1, 5)]
    return {'required_vip_bins': [item(k) for k in selected], 'interval_bins': timing, 'vip_interleave_depth': depth}
