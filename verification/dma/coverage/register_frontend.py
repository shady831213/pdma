"""Prove AXI4-Lite request and response credit ownership on an emitted DMA snapshot."""
import argparse
from pathlib import Path

from proof import complete, inputs, register_ports
from induction import TOP, check_queries, open_snapshot, transition


def invariant(prefix, state):
    def net(signal, state):
        return f'(|{TOP}_n {prefix}{signal}| {state})'

    active = net('active', state)
    write = net('active_write', state)
    claims = [f'(=> {net("request_valid", state)} {active})']
    for busy, response, direction, slots in (
        ('write_busy', 'b_valid', write, ('aw_full', 'w_full')),
        ('read_busy', 'r_valid', f'(not {write})', ('ar_full',)),
    ):
        executing = f'(and {active} {direction})'
        held = net(response, state)
        reserved = net(busy, state)
        claims.append(f'(not (and {executing} {held}))')
        claims.append(f'(= {reserved} (or {executing} {held}))')
        claims.extend(f'(=> {reserved} (not {net(slot, state)}))' for slot in slots)
    return '(and ' + ' '.join(claims) + ')'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--jobs', type=int, default=1)
    args = parser.parse_args()
    snapshot, output, configuration = open_snapshot(args)
    binding = inputs(snapshot, Path(__file__).stem)
    results = {}
    for clock, prefix, _ in register_ports(configuration):
        port = output / clock
        port.mkdir()
        results[clock] = verify_port(snapshot, port, clock, prefix, binding, args.jobs)
    complete(output, binding, results if len(results) > 1 else results['reg'])


def verify_port(snapshot, output, clock, prefix, binding, jobs):
    def net(signal, state):
        return f'(|{TOP}_n {prefix}{signal}| {state})'

    flops = ['request_valid', 'active', 'active_write', 'write_busy', 'read_busy', 'b_valid', 'r_valid',
             'aw_storage.g_forward.stored', 'w_storage.g_forward.stored', 'ar_storage.g_forward.stored']
    transition(snapshot, output, clock + '_clk', [prefix + key for key in flops],
               [prefix + key for key in ('aw_full', 'w_full', 'ar_full')])
    prior = invariant(prefix, 'a')
    queries = [
        ('reset', [f'(not (|{TOP}_n {clock}_rst_n| a))', f'(not {prior})'], 'unsat'),
        ('inductive-step', [prior, f'(|{TOP}_t| a b)', f'(not {invariant(prefix, "b")})'], 'unsat'),
        ('held-read-during-write', [prior, net('active', 'a'), net('active_write', 'a'), net('r_valid', 'a')], 'sat'),
        ('held-write-during-read', [prior, net('active', 'a'), f'(not {net("active_write", "a")})',
                                    net('b_valid', 'a')], 'sat'),
    ]
    return check_queries(binding, output, queries, jobs)


if __name__ == '__main__':
    main()
