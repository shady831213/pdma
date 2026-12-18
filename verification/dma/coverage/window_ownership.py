"""Prove retained data, row and credit ownership for the qualified burst window."""
import argparse
from pathlib import Path

from proof import core_path, inputs, transfer_counters
from induction import TOP, check_queries, open_snapshot, transition


def claims(state, channels, slots, net, bit):
    def wire(key):
        return net(state, key)

    valid = f'(or {wire("prepared")} {wire("loading")})'
    slot_extend = slots - (slots-1).bit_length()
    writable = f'(bvlshr {wire("writable")} ((_ zero_extend {slot_extend}) {wire("prepared_slot")}))'
    invariants = {
        'owner-range': f'(bvule {wire("selected")} (_ bv{channels-1} 3))',
        'exclusive': f'(not (and {wire("prepared")} {wire("loading")}))',
        'cache-owner': f'(=> {valid} (= {wire("cache_owner")} {wire("selected")}))',
        'copy-cache': f'(=> {valid} (not {wire("fill")}))',
        'write-row': f'(=> {valid} (= ((_ extract 0 0) {writable}) #b1))',
    }
    for channel in range(channels):
        inactive = f'(not {bit(state, "active", channel)})'
        for signal in ('all_free', 'drained'):
            invariants[f'{signal}-{channel}'] = f'(=> {inactive} {bit(state, signal, channel)})'
    return invariants


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--jobs', type=int, default=1)
    args = parser.parse_args()
    snapshot, output, config = open_snapshot(args)
    binding = inputs(snapshot, Path(__file__).stem)
    channels, slots = config['channels'], config['slots']
    core = core_path(snapshot, config)
    engine = core + '.datapath.execution.'
    window = engine + 'copy.'

    def net(state, key):
        return f'(|{TOP}_n {window}{key}| {state})'

    def bit(state, key, index):
        return f'(= ((_ extract {index} {index}) {net(state, key)}) #b1)'

    state = [window + key for key in ('active', 'states', 'prepared', 'loading', 'prepared_slot', 'cache_owner')]
    state.extend(transfer_counters(core, window, channels))
    state.extend(engine + key for key in ('owner', 'descriptor'))
    observed = [window + key for key in ('all_free', 'drained', 'fill', 'selected', 'sending', 'done',
                                         'readable', 'writable')]
    widths = transition(snapshot, output, 'core_clk', state, observed)
    if widths[window+'states'] != 3*channels*slots or widths[window+'selected'] != 3 or slots != 8:
        raise ValueError('Unreviewed burst-row encoding')

    prior, after = (claims(t, channels, slots, net, bit) for t in ('a', 'b'))
    step = f'(|{TOP}_t| a b)'
    structural = [prior[k] for k in ('owner-range', 'exclusive', 'cache-owner', 'copy-cache', 'write-row')]
    queries = [('reset', [f'(not (|{TOP}_n core_rst_n| a))', f"(not (and {' '.join(prior.values())}))"], 'unsat')]
    for key in ('owner-range', 'exclusive', 'cache-owner', 'copy-cache'):
        queries.append((key, [step, *structural, f'(not {after[key]})'], 'unsat'))

    def row(st, channel, slot):
        # Slang lays out the packed vector with row zero at the high end.
        low = 3 * (channels * slots - 1 - channel * slots - slot)
        return f'((_ extract {low+2} {low}) {net(st, "states")})'

    # Check every physical row, including unselected channels. A pending
    # write may issue, but it cannot turn into a new read in one step.
    for label, target, expected in [('write-to-read', '#b001', 'unsat'), ('write-issue', '#b100', 'sat')]:
        edges = [f'(and (= {row("a", c, s)} #b011) (= {row("b", c, s)} {target}))'
                 for c in range(channels) for s in range(slots)]
        queries.append((label, [step, prior['owner-range'], f"(or {' '.join(edges)})"], expected))

    for channel in range(channels):
        chosen = f'(= {net("a", "selected")} (_ bv{channel} 3))'
        no_send = f'(=> {bit("a", "done", channel)} (not (and {net("a", "sending")} {chosen})))'
        queries.append((f'done-excludes-send-{channel}', [*structural, f'(not {no_send})'], 'unsat'))

        def free_row(st, slot):
            return f'(= {row(st, channel, slot)} #b000)'

        rows = ' '.join(free_row('a', slot) for slot in range(slots))
        queries.append((f'row-layout-{channel}', [f'(distinct {bit("a", "all_free", channel)} (and {rows}))'], 'unsat'))
        # Bind the two encodings used above to the actual issue masks.
        mismatches = [f'(distinct {bit("a", mask, slot)} (= {row("a", channel, slot)} {code}))'
                      for slot in range(slots) for mask, code in [('readable', '#b001'), ('writable', '#b011')]]
        queries.append((f'row-masks-{channel}', [chosen, f"(or {' '.join(mismatches)})"], 'unsat'))
        for slot in range(slots):
            selection = [f'(= {net("b", "selected")} (_ bv{channel} 3))',
                         f'(= {net("b", "prepared_slot")} (_ bv{slot} 3))']
            queries.append((f'cached-row-{channel}-{slot}',
                            [step, *structural, *selection, f'(not {after["write-row"]})'], 'unsat'))
            # Split acquisition and stuttering by the previous active bit.
            # A stronger proof of each row avoids assuming its siblings are free.
            for active in (False, True):
                was_active = f'(= {bit("a", "active", channel)} {str(active).lower()})'
                terms = [step, no_send, was_active, f'(not {bit("b", "active", channel)})',
                         f'(not {free_row("b", slot)})']
                if not active:
                    terms.append(free_row('a', slot))
                queries.append((f'inactive-row-{channel}-{slot}-{int(active)}', terms, 'unsat'))
        key = f'drained-{channel}'
        queries.append((key, [step, no_send, prior[key], f'(not {after[key]})'], 'unsat'))
    for key, witness in [('prepared-data', net('a', 'prepared')), ('retiring-owner', bit('a', 'done', 0))]:
        queries.append((key, [*prior.values(), witness], 'sat'))
    check_queries(binding, output, queries, args.jobs)


if __name__ == '__main__':
    main()
