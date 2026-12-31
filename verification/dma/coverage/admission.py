"""Prove command admission, SG ownership and span retirement on an RTL snapshot."""
import argparse
from pathlib import Path

from proof import core_path, inputs, transfer_counters
from induction import TOP, check_queries, open_snapshot, transition


def index_bits(depth):
    return max(1, (depth - 1).bit_length())


def admission_state(snapshot, output, config, core, prefix):
    channels, slots = config['channels'], config['slots']
    state = [prefix + name for name in ('locked', 'owner', 'contexts', 'closing', 'bug',
                                        'segments.waiting', 'segments.states', 'descriptor',
                                        'copy_start', 'copy.active', 'copy.frozen', 'copy.protocol_error',
                                        'copy.recovering', 'copy.states', 'copy.error_code')]
    state.extend(transfer_counters(core, prefix + 'copy.', channels))
    state.append(core + '.control.global_pending')
    # Older snapshots only have the reset mask. Where present, keep the
    # acknowledgement flop too. Cutting it lets the solver drop an SG grant
    # without ever requesting a drain.
    units = (snapshot / 'sources.f').read_text().splitlines()
    if any('memory_drained' in (snapshot / unit).read_text() for unit in units):
        state.append(core + '.control.memory_drained')
    # Trace the register that actually drives the row number. The slot
    # port itself is only wiring. Older snapshots predate the library pool.
    sources = (snapshot / 'design.sha256').read_text().splitlines()
    pooled = any(row.endswith('/modules/allocation/ordered_slot_pool.veryl') for row in sources)
    reader = 'slots.cursors.head_index' if pooled else 'reader'
    fetch_heads = []
    cursors = {}
    for channel in range(channels):
        state.append(prefix + f'parked_descriptor[{channel}]')
        fetch = f'{core}.datapath.producers[{channel}].active.fetch.'
        head, complete = fetch + reader, fetch + 'complete'
        state.extend((head, complete))
        if pooled:
            # The reservation count qualifies the head alongside the payload bit.
            state.append(fetch + 'slots.reserved.level')
        fetch_heads.append((head, complete))
        # An unused Copy index could alias the first row of the next channel.
        # Retain both driving registers when their widths allow such an index.
        if pooled and slots < 1 << index_bits(slots):
            for name in ('head', 'allocate'):
                signal = f'{prefix}copy.pending[{channel}].slots.{name}_index'
                state.append(signal)
                cursors[f'copy-{name}-{channel}'] = (signal, slots)

    observed = [prefix + name for name in ('current', 'head_valid', 'span_last', 'segmented',
                                           'copy_done', 'copy_cancel', 'copying', 'copy.all_free', 'copy_error',
                                           'payload.valid', 'globally_stopped')]
    widths = transition(snapshot, output, 'core_clk', state, observed, memory='*parked_descriptor')
    for channel, (head, complete) in enumerate(fetch_heads):
        cursors[f'fetch-{channel}'] = (head, widths[complete])
    return widths, cursors


def claims(state, channels, widths, core, prefix, cursors):
    def net(name):
        return f'(|{TOP}_n {name}| {state})'

    def engine(name):
        return net(prefix + name)

    def bit(vector, index):
        return f'(= ((_ extract {index} {index}) {vector}) #b1)'

    # Both packed structs declare phase first, and the unpacked channel arrays
    # descend from the most significant record (channel zero) in slang's model.
    context_bits = widths[prefix + 'current']
    walk_bits, remainder = divmod(widths[prefix + 'segments.states'], channels)
    if remainder or walk_bits != 454 or widths[prefix + 'contexts'] != channels * context_bits:
        raise ValueError('Inconsistent per-channel state widths')
    owner, locked = engine('owner'), engine('locked')
    pending = net(core + '.control.global_pending')
    acknowledgement = core + '.control.memory_drained'
    drained = net(acknowledgement) if acknowledgement in widths else 'false'
    busy = f'(distinct {pending} (_ bv0 {channels}))'
    result = {'owner-range': f'(bvule {owner} (_ bv{channels-1} {widths[prefix+"owner"]}))'}
    for label, (name, depth) in cursors.items():
        bits = widths[name]
        if bits != index_bits(depth):
            raise ValueError(f'Unexpected index width for {name}')
        if depth < 1 << bits:
            cursor = net(name)
            bound = f'(not {cursor})' if bits == 1 else f'(bvult {cursor} (_ bv{depth} {bits}))'
            result['range-' + label] = bound
    for index in range(channels):
        named = f'(= {owner} (_ bv{index} {widths[prefix+"owner"]}))'
        chosen = f'(and {locked} {named})'
        top = (channels-index)*context_bits-1
        phase = f'((_ extract {top} {top-3}) {engine("contexts")})'
        idle, walking = f'(= {phase} #b0000)', f'(= {phase} #b0001)'
        top = (channels-index)*walk_bits-1
        receiving = f'(= ((_ extract {top} {top-2}) {engine("segments.states")}) #b011)'
        waiting = bit(engine('segments.waiting'), index)
        closing, fatal = bit(engine('closing'), index), engine('bug')
        current_reset = bit(pending, index)
        result[f'head-{index}'] = f'(=> (and {chosen} {idle}) {bit(engine("head_valid"), index)})'
        result[f'walk-{index}'] = f'(=> {walking} (or {chosen} {closing} {fatal}))'
        result[f'list-read-{index}'] = f'(=> {waiting} (or (and {chosen} {walking} {receiving}) {closing} {fatal}))'
        result[f'reset-{index}'] = f'(=> {current_reset} {closing})'
        # The last clear removes global_pending, but a held stop still owns
        # every channel. Prove the same empty state through physical reset.
        collected = f'(or {drained} (and {busy} (not {current_reset})))'
        result[f'cleared-{index}'] = f'(=> {collected} (and {idle} (not {waiting}) (not {chosen})))'

        # WalkState holds two packed 192-bit cursors. Each available count is
        # the low 64 bits of its cursor. Check the interpretation against the
        # actual span_last port for every possible selected owner.
        base = (channels-index-1)*walk_bits

        def field(high, low):
            return f'((_ extract {base+high} {base+low}) {engine("segments.states")})'

        length = f'(ite (= {field(384, 384)} #b1) {field(255, 192)} {field(63, 0)})'
        last = f'(= {field(448, 385)} {length})'
        result[f'walker-layout-{index}'] = f'(=> {named} (= {engine("span_last")} {last}))'
        live = f'(not (or {closing} {fatal}))'
        copying = f'(= {phase} #b0010)'
        # A suspended channel keeps its own descriptor until its next grant.
        desc = f'(ite {chosen} {engine("descriptor")} {engine(f"parked_descriptor[{index}]")})'
        sg = f'(and (= ((_ extract 7 0) {desc}) #x00) (distinct ((_ extract 9 8) {desc}) #b00))'
        scalar = f'(or {idle} ' + ' '.join(f'(= {phase} (_ bv{value} 4))' for value in (3, 4, 5, 10)) + ')'
        returning = f'(or (= {phase} #b0100) (= {phase} #b1000))'
        result[f'cleared-span-{index}'] = f'(=> {collected} {last})'
        result[f'scalar-span-{index}'] = f'(=> (and {live} {scalar}) {last})'
        result[f'return-owner-{index}'] = f'(=> (and {live} {returning}) {chosen})'
        result[f'linear-span-{index}'] = f'(=> (and {live} {copying} (not {sg})) {last})'
        result[f'walk-descriptor-{index}'] = f'(=> (and {live} {walking}) {sg})'
        result[f'terminal-span-{index}'] = (
            f'(=> (and {named} {copying} (not {closing}) (not {engine("segmented")})) {last})')

        # Start, fault, suspend, resume and terminal retirement must retain the
        # same channel. An ungranted, resumable owner still has a reserved row.
        active = bit(engine('copy.active'), index)
        frozen = bit(engine('copy.frozen'), index)
        recovering = bit(engine('copy.recovering'), index)
        protocol = bit(engine('copy.protocol_error'), index)
        high = (channels-index)*32-1
        error = f'((_ extract {high} {high-31}) {engine("copy_error")})'
        healthy = f'(and {live} (not {protocol}) (= {error} #x00000000))'
        free = bit(engine('copy.all_free'), index)
        start = bit(engine('copy_start'), index)
        done = bit(engine('copy_done'), index)
        cancel = bit(engine('copy_cancel'), index)
        reporting = ' '.join(f'(= {phase} (_ bv{op} 4))' for op in (6, 7, 8, 9))
        result[f'collected-window-{index}'] = f'(=> {collected} (not (or {start} {active})))'
        result[f'start-owner-{index}'] = f'(=> {start} (and {copying} {chosen}))'
        result[f'active-or-stopping-{index}'] = f'(=> (and {active} {live}) (or {copying} {reporting}))'
        result[f'start-empty-{index}'] = f'(=> (and {start} {live}) (not {active}))'
        result[f'inactive-clean-{index}'] = f'(=> (not {active}) (and (not {frozen}) (not {protocol}) (= {error} #x00000000)))'
        result[f'active-copy-{index}'] = f'(=> (and {active} {healthy}) {copying})'
        result[f'parked-row-{index}'] = f'(=> (and {active} {healthy} {frozen}) (not {free}))'
        result[f'unowned-window-{index}'] = (
            f'(=> (and {active} {healthy} (not {chosen})) (and (or {frozen} {recovering}) (not {free})))')
        result[f'done-owner-{index}'] = f'(=> (and {done} (not {cancel})) {chosen})'
        result[f'completed-copy-{index}'] = f'(=> (and {named} {done} (not {cancel})) {engine("copying")})'
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('output', type=Path, help='New proof directory')
    parser.add_argument('--jobs', type=int, default=1, help='Concurrent independent solver queries')
    args = parser.parse_args()
    snapshot, output, config = open_snapshot(args)
    binding = inputs(snapshot, Path(__file__).stem)
    channels = config['channels']
    core = core_path(snapshot, config)
    prefix = core + '.datapath.execution.'
    widths, cursors = admission_state(snapshot, output, config, core, prefix)
    prior = claims('a', channels, widths, core, prefix, cursors)
    queries = [('reset', [f'(not (|{TOP}_n core_rst_n| a))', f"(not (and {' '.join(prior.values())}))"], 'unsat')]
    derived = ('walker-layout-', 'done-owner-', 'completed-copy-')
    for name, claim in claims('b', channels, widths, core, prefix, cursors).items():
        # Prove cursor bounds separately. Every partition depends on the other
        # channels staying within their own rows. All remaining facts are local.
        suffix = '-' + name.rsplit('-', 1)[-1]
        local = [value for key, value in prior.items() if not key.startswith(derived)
                 and (key == 'owner-range' or key.startswith('range-') or key.endswith(suffix))]
        if name.startswith('range-'):
            assumptions = [f'(|{TOP}_t| a b)', prior[name], f'(not {claim})']
        elif name.startswith('walker-layout-'):
            assumptions = [f'(not {prior[name]})']
        elif name.startswith(derived):
            assumptions = [*local, f'(not {prior[name]})']
        else:
            assumptions = [f'(|{TOP}_t| a b)', *local, f'(not {claim})']
        queries.append((name, assumptions, 'unsat'))
    # Test the upstream offer before the execution mux gates memory.valid.
    # Use only owner range and the per-channel reset invariants proved above.
    reset_facts = [v for k, v in prior.items() if k.startswith(('owner-range', 'reset-', 'cleared-'))]
    offer = f'(|{TOP}_n {prefix}payload.valid| a)'
    stopped = f'(|{TOP}_n {prefix}globally_stopped| a)'
    busy = f'(distinct (|{TOP}_n {core}.control.global_pending| a) (_ bv0 {channels}))'
    queries.append(('stop-excludes-offer', [*reset_facts, stopped, offer], 'unsat'))
    queries.append(('payload-witness', [*prior.values(), offer], 'sat'))
    queries.append(('reset-busy-witness', [*prior.values(), stopped, busy], 'sat'))
    high = widths[prefix + 'current']-1
    queries.append(('admitted-head-witness', [*prior.values(), f'(|{TOP}_n {prefix}locked| a)',
          f'(= ((_ extract {high} {high-3}) (|{TOP}_n {prefix}current| a)) #b0000)'], 'sat'))
    for name, sg in [('linear', False), ('intermediate-sg', True)]:
        queries.append((name + '-copy-witness', [*prior.values(), f'(|{TOP}_n {prefix}locked| a)',
              f'(= ((_ extract {high} {high-3}) (|{TOP}_n {prefix}current| a)) #b0010)',
              f'(= (|{TOP}_n {prefix}closing| a) (_ bv0 {channels}))',
              f'(= (|{TOP}_n {prefix}segmented| a) {str(sg).lower()})',
              f'(= (|{TOP}_n {prefix}span_last| a) {str(not sg).lower()})'], 'sat'))
    queries.append(('completed-span-witness', [*prior.values(), f'(|{TOP}_n {prefix}segmented| a)',
                    f'(|{TOP}_n {prefix}copying| a)', f'(= (|{TOP}_n {prefix}owner| a) (_ bv0 {widths[prefix+"owner"]}))',
                    f'(= ((_ extract 0 0) (|{TOP}_n {prefix}copy_done| a)) #b1)',
                    f'(= ((_ extract 0 0) (|{TOP}_n {prefix}copy_cancel| a)) #b0)'], 'sat'))
    check_queries(binding, output, queries, args.jobs)


if __name__ == '__main__':
    main()
