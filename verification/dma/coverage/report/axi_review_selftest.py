"""Exercise protocol-coverage attribution, native thresholds and wire evidence."""
from hashlib import sha256
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from axi_returns import ERROR, SPLIT, WORD, atomic_goals, atomic_samples
from axi_vip import port_instances, PREFIX, READ, STROBE, WRITE, goals, report_bins
from review_axi import COPY, RESET, pin_goals, pin_samples, review


PROFILE = dict(channels=2, register_bits=32, memory_bits=64, read_outstanding=8,
               write_outstanding=8, burst_beats=8, atomic32=True, atomic64=True, slots=8, prefetch_depth=2)


def page(header, count):
    return (f'{header}\nUser Defined Bins for ARVALID_before_ARREADY\n'
            f'arvalid_before_arready   {count}   3\n--------------------\n')


def trace(*records):
    return b''.join(b'PDMA_AXI_PIN ' + record.encode() + b'\n' for record in records)


class AtomicReturns(unittest.TestCase):
    def test_actual_id_order_and_both_return_orders(self):
        log = trace('AR 1', 'AW 1 0 0 3 1 0', 'AW 1 48 0 3 1 0',
                    'AW 3 48 0 3 1 0', 'R 1 3 1', 'B 1 3', 'R 3 0 1',
                    'B 1 2', 'B 3 2', 'R 1 2 1', 'END')
        rows = atomic_samples(log, PROFILE)
        self.assertEqual([(v['id'], v['r'], v['b']) for v in rows], [(1, [2], 2), (3, [0], 2)])
        result = atomic_goals([dict(v, test=ERROR) for v in rows], PROFILE)
        self.assertTrue(result['swap_slverr_r_and_b'])
        self.assertFalse(result['swap_okay_r_slverr_b'])

    def test_cannot_combine_status_from_different_operations(self):
        log = trace('AW 1 48 0 3 1 0', 'B 1 0', 'R 1 2 1',
                    'AW 1 48 0 3 1 0', 'R 1 0 1', 'B 1 2', 'END')
        rows = atomic_samples(log, PROFILE)
        checks = atomic_goals([dict(v, test=t) for t in (SPLIT, ERROR) for v in rows], PROFILE)
        self.assertFalse(checks['swap_slverr_r_and_b'])
        self.assertTrue(checks['swap_okay_r_slverr_b'])

    def test_compare_width_placement_and_multibeat_status(self):
        cfg = dict(PROFILE, memory_bits=32)
        log = trace('AW 1 49 3 2 2 8', 'R 1 2 0', 'B 1 0', 'R 1 0 1', 'END')
        row, = atomic_samples(log, cfg)
        self.assertEqual((row['op'], row['bits'], row['upper'], row['r']), ('compare', 64, True, [2, 0]))
        self.assertFalse(atomic_goals([dict(row, test=WORD)], cfg)['compare_64_upper'])
        swap = trace('AW 1 48 1 2 1 0', 'R 1 2 0', 'B 1 2', 'R 1 0 1', 'END')
        row, = atomic_samples(swap, cfg)
        self.assertTrue(atomic_goals([dict(row, test=ERROR)], cfg)['swap_slverr_r_and_b'])
        for bad in (log.replace(b'2 2 8', b'2 1 8'), log.replace(b'2 0\n', b'2 1\n')):
            with self.assertRaises(ValueError):
                atomic_samples(bad, cfg)

    def test_reset_discards_partial_and_end_rejects_truncation(self):
        log = trace('AW 1 48 0 3 1 0', 'R 1 2 1', 'RESET',
                    'AW 1 16 0 2 1 0', 'B 1 0', 'END')
        row, = atomic_samples(log, PROFILE)
        self.assertEqual((row['op'], row['bits'], row['r'], row['b']), ('add', 32, [], 0))
        for records in [('AW 1 48 0 3 1 0', 'B 1 2', 'END'), ('AR 1',),
                        ('AW 1 16 0 2 1 0', 'R 1 0 1', 'B 1 0', 'END'),
                        ('AW 1 48 0 3 1 0', 'RESET', 'B 1 2', 'END'),
                        ('AW 1 X 0 3 1 0', 'END'), ('END', 'END')]:
            with self.subTest(records=records), self.assertRaises(ValueError):
                atomic_samples(trace(*records), PROFILE)

    def test_disabled_width_is_outside_denominator_and_must_not_issue(self):
        disabled = dict(PROFILE, atomic32=False, atomic64=False)
        self.assertEqual(atomic_goals([], disabled), {})
        self.assertFalse(any('trans_cross_atomic_' in g for _, g, _, _ in goals(disabled)))
        with self.assertRaises(ValueError):
            atomic_samples(trace('AW 1 16 0 2 1 0', 'B 1 0', 'END'), disabled)


class ProtocolReview(unittest.TestCase):
    def test_split_register_monitors_keep_independent_counts(self):
        cfg = dict(PROFILE, register_ports=2)
        text = (f'Group : {PREFIX}{READ}\n'
                + page(f'Group Instance : uvm_test_top.env.work_port.bus.master[0]_{READ}', 3)
                + page(f'Group Instance : uvm_test_top.env.admin_port.bus.master[0]_{READ}', 2))
        rows = report_bins(text, cfg)['required_vip_bins']
        hits = {row['port']: row['hit'] for row in rows if row['point'] == 'ARVALID_before_ARREADY'}
        self.assertEqual(hits, {'register': True, 'admin': False, 'memory': False})

    def test_monitor_and_shape_thresholds(self):
        def group(package, shape, register, memory):
            return (page(f'Group : {package}{READ}::SHAPE{shape}', 100)
                    + page(f'Group Instance : uvm_test_top.env.{port_instances(PROFILE)["register"]}_{READ}', register)
                    + page(f'Group Instance : uvm_test_top.env.{port_instances(PROFILE)["memory"]}_{READ}', memory))

        text = group(PREFIX, 1, 2, 3) + group(PREFIX, 2, 2, 0) + group('other::', 1, 10, 10)
        result = report_bins(text, PROFILE)
        points = {(x['port'], x['bin']): x for x in result['required_vip_bins']}
        key = 'arvalid_before_arready'
        self.assertEqual(points['register', key]['shapes'], [{'count': 2, 'at_least': 3}] * 2)
        self.assertFalse(points['register', key]['hit'])
        self.assertTrue(points['memory', key]['hit'])
        self.assertEqual(points['memory', 'arready_before_arvalid']['shapes'], [])

    def test_native_cross_uses_exact_instance_table_and_row(self):
        group = 'trans_cross_axi4_arburst_arlen_rresp'
        point = 'axi4_arburst_arlen_rresp'

        def table(name, rows):
            return (f'Automatically Generated Cross Bins for {name}\n\nCovered bins\n\n'
                    'read_xact_type burst_type burst_length rresp COUNT AT LEAST\n'
                    + rows + '--------------------\n')

        def page(port, tables):
            return f'Group Instance : uvm_test_top.env.{port_instances(PROFILE)[port]}_{group}\n' + tables

        row = 'read_xact incr_burst burst_length_008 okay_resp 1 2\n'
        error = 'read_xact incr_burst burst_length_003 decerr_resp 2 2\n'
        for_other = table(point, row.replace('1 2', '3 2'))
        text = (f'Group : {PREFIX}{group}::SHAPE1\n' + for_other + page('register', for_other)
                + page('memory', table('another_cross', row.replace('1 2', '3 2')) + table(point, row + error)))
        result = report_bins(text + text, PROFILE)['required_vip_bins']
        selected = {v['bin']: v for v in result if v['point']==point}
        self.assertFalse(selected['read_xact incr_burst burst_length_008 okay_resp']['hit'])
        self.assertTrue(selected['read_xact incr_burst * decerr_resp']['hit'])
        self.assertFalse(selected['read_xact incr_burst * slverr_resp']['hit'])

    def test_profile_scope(self):
        targets = set(goals(dict(PROFILE, channels=1, register_bits=64, memory_bits=128, read_outstanding=1)))
        self.assertIn(('register', STROBE, 'wstrb', 'wstrb_all_zero_one_data_width_64'), targets)
        self.assertIn(('memory', STROBE, 'wstrb', 'wstrb_all_ones_128'), targets)
        self.assertFalse(any('diff_' in group or 'ooo' in group or 'same_arid' in group for _, group, _, _ in targets))
        self.assertTrue(any('same_awid' in group for _, group, _, _ in targets))
        self.assertIn(('memory', WRITE, 'WVALID_before_AWVALID', 'wvalid_before_awvalid'), targets)

    def test_burst_length_uses_native_hex_names_and_boundary(self):
        bins = {key[3] for key in goals(dict(PROFILE, memory_bits=1024, burst_beats=64))}
        self.assertIn('read_xact incr_burst burst_length_00a okay_resp', bins)
        self.assertIn('write_xact incr_burst burst_length_020 okay_resp', bins)
        self.assertNotIn('write_xact incr_burst burst_length_021 okay_resp', bins)

    def test_pin_evidence_requires_same_run_and_scenario(self):
        row = dict(test=COPY, peak_ar=4, peak_aw=4, r_overtakes=1, b_overtakes=1, interleaves=5, partial_rids=1, fetch_peak=2)
        samples = [row, dict(row, interleaves=0, partial_rids=2)]
        self.assertEqual(pin_goals(samples, PROFILE), {'same_id_fetch_reads': True, 'cross_id_read_completion': True,
                         'overlapping_read_bursts': False, 'peer_b_during_reset': False})
        samples += [dict(row, partial_rids=2), dict(row, test=RESET)]
        self.assertTrue(all(pin_goals(samples, PROFILE).values()))

    def test_native_detail_must_match_merge_and_report(self):
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory)
            pages = report / 'dma/group-bins/grpinfo.txt'
            pages.parent.mkdir(parents=True)
            pages.write_text('Group : other::sample\n')
            config = report / 'configuration.txt'
            config.write_text(json.dumps(PROFILE))
            (report / 'flow.sha256').write_text(f'{sha256(config.read_bytes()).hexdigest()}  {config}\n')
            stamp = report / 'dma/report-source.json'
            digest = sha256(pages.read_bytes()).hexdigest()
            with patch('review_axi.merged_runs', return_value=(report, 'merge-A', {})):
                stamp.write_text(json.dumps({'database': 'merge-B', 'pages': {'group-bins/grpinfo.txt': digest}}))
                with self.assertRaisesRegex(ValueError, 'do not match the completed merge'):
                    review(report)
                stamp.write_text(json.dumps({'database': 'merge-A', 'pages': {'group-bins/grpinfo.txt': digest}}))
                self.assertFalse(any(x['hit'] for x in review(report)['required_vip_bins']))
                pages.write_text('Group : other::replacement\n')
                with self.assertRaisesRegex(ValueError, 'do not match the completed merge'):
                    review(report)

    def test_pin_evidence_survives_binary_logs_and_rejects_edits(self):
        with tempfile.TemporaryDirectory() as directory:
            run = Path(directory)
            (run / 'invocation.txt').write_text('simv +PDMA_AXI_ACTIVITY\n')
            (run / 'status.txt').write_text('simulation_exit=0\n')
            (run / 'test.txt').write_text(COPY + '\n')
            (run / 'seed.txt').write_text('19\n')
            log = run / 'simulation.log'
            log.write_bytes(b'\x80\n' + f'PDMA_VIP_PASS test={COPY}\n'.encode()
                            + b'PDMA_AXI_ACTIVITY peak_AR=4 peak_AW=1 RLAST_overtakes=2 B_overtakes=0 '
                              b'interleaved_R_switches=3 peak_partial_RIDs=2\n')
            manifest = run / 'artifacts.sha256'
            def stamp(names):
                manifest.write_text(''.join(f'{sha256((run / n).read_bytes()).hexdigest()}  {n}\n' for n in names))
            stamp(['status.txt', 'invocation.txt', 'test.txt', 'seed.txt'])
            with self.assertRaisesRegex(ValueError, 'Missing simulation artifact binding'):
                pin_samples({(COPY, '19'): run})
            stamp(['simulation.log', 'status.txt', 'invocation.txt', 'test.txt', 'seed.txt'])
            self.assertEqual(pin_samples({(COPY, '19'): run})[0]['partial_rids'], 2)
            with self.assertRaisesRegex(ValueError, 'No passing simulation'):
                pin_samples({(RESET, '19'): run})
            log.write_bytes(log.read_bytes().replace(b'peak_partial_RIDs=2', b'peak_partial_RIDs=3'))
            with self.assertRaisesRegex(ValueError, 'Unverified simulation artifact'):
                pin_samples({(COPY, '19'): run})


if __name__ == '__main__':
    unittest.main()
