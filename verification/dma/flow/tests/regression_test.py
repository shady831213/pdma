"""Exercise the public plans and evidence readers without a simulator."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

FLOW = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(FLOW))
import bandwidth
import regression_plan as plan
from configuration import resolve
from coverage_inputs import matches_simulation


def configuration(name):
    return resolve(json.loads((plan.RTL / 'profiles' / f'{name}.json').read_text()))


class RegressionTest(unittest.TestCase):
    def test_profile_specific_cases(self):
        # The same channel count has different required scenarios at each width.
        direct = set(plan.qualification(configuration('direct-8ch-64')))
        managed = set(plan.qualification(configuration('managed-8ch-64')))
        wide = set(plan.qualification(configuration('managed-8ch-512')))
        self.assertEqual(direct, managed)
        self.assertLess(managed, wide)
        self.assertIn(('pdma_fetch_failure_frontier_test', '101'), wide - managed)
        for name in plan.PROFILES:
            config = configuration(name)
            pairs = plan.qualification(config)
            self.assertEqual({name for name, _ in pairs}, set(plan.test_list('dut')))
            self.assertEqual(len(set(pairs)), len(pairs))

    def test_wrong_profile_is_not_silently_accepted(self):
        config = configuration('managed-8ch-64')
        with self.assertRaisesRegex(ValueError, 'bandwidth profile'):
            bandwidth.check_profile(config, 8, 64)
        with self.assertRaisesRegex(ValueError, 'qualification profile'):
            plan.qualification(resolve(dict(bandwidth.profile(8, 512), read_outstanding=4)))

    def test_public_schedule(self):
        with tempfile.TemporaryDirectory() as tmp:
            build = Path(tmp)
            (build / 'configuration.txt').write_text(json.dumps(configuration('default')))
            command = [sys.executable, FLOW / 'regression_plan.py', build, '--qualification']
            env = {k: v for k, v in os.environ.items() if not k.startswith('PDMA_')}
            rows = subprocess.check_output(command, text=True, env=env).splitlines()
            self.assertIn('pdma_sg_throughput_test 19 +PDMA_SG_SPAN_BUDGET=157', rows)
            self.assertIn('pdma_window_replay_test 101', rows)
            for extra, args in [({'PDMA_TESTS': 'pdma_sg_throughput_test'}, []),
                                ({'PDMA_CLOCK_MODE': 'fixed'}, []), ({}, ['19'])]:
                failed = subprocess.run(command + args, env={**env, **extra}, capture_output=True)
                self.assertNotEqual(failed.returncode, 0)
                self.assertFalse(failed.stdout)

    def test_duplicate_measurement_field(self):
        log = 'UVM_INFO task [COPY_THROUGHPUT] bytes=123 bytes=64'
        with self.assertRaisesRegex(ValueError, 'Ambiguous'):
            bandwidth.records(log, 'COPY_THROUGHPUT', 1)

    def test_offset_copy_charges_both_partial_ends(self):
        # A 16 KiB copy starting inside the first word needs more than
        # 256 full words on each side of a 512-bit bus.
        line = ('UVM_INFO task [DRE_THROUGHPUT] bytes=16384 width=512 R=261 W=297 '
                'descriptor_to_fence_cycles=365 bytes_per_cycle=44.8877')
        self.assertEqual(bandwidth.unaligned_cycles(line, 512), 365)
        for bad in ('R=256', 'W=256', 'width=64', 'bytes=1024',
                    'descriptor_to_fence_cycles=296', 'bytes_per_cycle=64.0'):
            field = bad.split('=')[0] + '='
            changed = ' '.join(bad if t.startswith(field) else t for t in line.split())
            with self.subTest(bad), self.assertRaises(ValueError):
                bandwidth.unaligned_cycles(changed, 512)

    def test_simulator_arguments(self):
        args = ['build/simv', '+ntb_random_seed=7', '+UVM_TESTNAME=example', '-cm_dir', 'db']
        target = (Path('build'), Path('db'), 'example', 7)
        self.assertTrue(matches_simulation(args, *target))
        for invalid in [args[:-1], args + ['-cm_dir', 'db'], args + ['+ntb_random_seed=9']]:
            self.assertFalse(matches_simulation(invalid, *target))
