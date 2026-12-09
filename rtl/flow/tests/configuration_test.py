"""One profile must determine RTL, verification and implementation geometry."""
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import tomlkit

SOURCE = Path(__file__).resolve().parents[1] / 'configuration.py'
spec = importlib.util.spec_from_file_location('configuration', SOURCE)
configuration = importlib.util.module_from_spec(spec)
spec.loader.exec_module(configuration)


class ConfigurationTest(unittest.TestCase):
    def test_geometry_is_derived(self):
        c = configuration.resolve({'channels': 3, 'memory_bits': 128, 'burst_beats': 4,
                                   'slots': 5, 'read_outstanding': 2, 'write_outstanding': 7})
        self.assertEqual((c['memory_bytes'], c['burst_bytes'], c['row_bits'], c['rows'], c['slot_bits']),
                         (16, 64, 512, 15, 3))
        self.assertEqual((c['read_outstanding'], c['write_outstanding']), (2, 7))

    def test_dependent_parameters_cannot_diverge(self):
        for extra in ({'rows': 33}, {'burst_bytes': 64}, {'slot_bits': 4}, {'typo': 1}):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                configuration.resolve(extra)

    def test_illegal_profiles_fail_before_tools(self):
        for extra in ({'channels': 0}, {'channels': 9}, {'slots': 0}, {'register_bits': 16},
                      {'memory_bits': 96}, {'memory_bits': 2048}, {'read_outstanding': 0},
                      {'write_outstanding': False}, {'request_depth': 3}, {'receipt_depth': 1},
                      {'burst_beats': 257}, {'memory_bits': 32, 'burst_beats': 1}):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                configuration.resolve(extra)

    def test_profile_requires_an_object(self):
        for value in ([], [1, 2], False, 0, "channels"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                configuration.resolve(value)

    def test_queue_depth_respects_pinned_cell_constraint_contract(self):
        for key in ('request_depth', 'receipt_depth'):
            with self.subTest(key=key), self.assertRaises(ValueError):
                configuration.resolve({key: 2})
        c = configuration.resolve({'request_depth': 4, 'receipt_depth': 16})
        self.assertEqual((c['request_depth'], c['receipt_depth']), (4, 16))

    def test_memory_profile_selects_atomic_sideband_at_boundary(self):
        for version in (4, 5):
            with self.subTest(version=version), tempfile.TemporaryDirectory() as tmp:
                dst = Path(tmp) / 'project'
                configuration.project(dst, configuration.resolve({'memory_axi_version': version}))
                source = (dst / 'src/profile.veryl').read_text()
                self.assertEqual("awatop: output" in source, version == 5)
        with self.assertRaises(ValueError):
            configuration.resolve({'memory_axi_version': 3})
        self.assertEqual(configuration.resolve()['atomic32'], 0)
        self.assertEqual(configuration.resolve({'atomic32': 1})['atomic32'], 1)
        for extra in ({'atomic32': 2}, {'atomic32': True}, {'atomic32': 1, 'memory_axi_version': 4}):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                configuration.resolve(extra)

    def test_native_atomic64_selects_width_independently(self):
        for a32 in (0, 1):
            for a64 in (0, 1):
                c = configuration.resolve({'atomic32': a32, 'atomic64': a64})
                with self.subTest(a32=a32, a64=a64), tempfile.TemporaryDirectory() as tmp:
                    dst = Path(tmp) / 'project'
                    configuration.project(dst, c)
                    for bits, enabled in ((32, a32), (64, a64)):
                        self.assertIn(f'ATOMIC{bits}: {str(bool(enabled)).lower()}',
                                      (dst / 'src/profile.veryl').read_text())
                        self.assertIn(f'`define PDMA_ATOMIC{bits} {enabled}',
                                      (dst / 'configuration.svh').read_text())
        for profile in ({'atomic64': 2}, {'atomic64': True}, {'atomic64': 1, 'memory_axi_version': 4},
                        {'atomic64': 1, 'memory_bits': 32, 'burst_beats': 3}):
            with self.subTest(profile=profile), self.assertRaises(ValueError):
                configuration.resolve(profile)
        self.assertEqual(configuration.resolve({'atomic64': 1, 'memory_bits': 32, 'burst_beats': 4})['burst_bytes'], 16)

    def test_configured_project_relocates_each_source_root(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rtl = root / 'rtl'
            rtl.mkdir()
            (rtl / 'Veryl.lock').touch()
            for name, build, roots in [
                ('multiple', '[build]\nsources = [\n "src", # first root\n "../shared cells",\n]\n',
                 [rtl / 'src', root / 'shared cells']),
                ('absolute', f'[build]\nsources = ["{root}/shared"]\n', [root / 'shared']),
                ('legacy', '[build]\nsource = "design"\n', [rtl / 'design']),
                ('default', '', [rtl]),
            ]:
                with self.subTest(name=name), patch.object(configuration, 'ROOT', root):
                    (rtl / 'Veryl.toml').write_text(
                        '[project]\nname = "demo"\nversion = "0.1.0"\n'
                        + build + '[metadata.fixture]\nsources = ["leave here"]\n')
                    dst = root / name
                    configuration.project(dst, configuration.resolve())
                    generated = tomlkit.loads((dst / 'Veryl.toml').read_text())
                    self.assertEqual(generated['build']['sources'], [*map(str, roots), 'src'])
                    self.assertEqual(generated['metadata']['fixture']['sources'], ['leave here'])

            (rtl / 'Veryl.toml').write_text('[build]\nsources = "src"\n')
            with patch.object(configuration, 'ROOT', root), self.assertRaises(ValueError):
                configuration.project(root / 'invalid', configuration.resolve())
            self.assertFalse((root / 'invalid').exists())

    def test_manifest_selects_real_sources_and_types(self):
        with tempfile.TemporaryDirectory() as tmp:
            dst = Path(tmp) / 'project'
            c = configuration.resolve({'channels': 8, 'register_bits': 64, 'memory_bits': 128, 'slots': 3})
            configuration.project(dst, c)
            native = (dst / 'src/profile.veryl').read_text()
            self.assertIn('DmaCore::<', native)
            self.assertIn('CHANNEL_COUNT: 8', native)
            self.assertIn('64, 16, 4, 35, 1, 2, 35, 2', native)
            self.assertIn('32, 8, 1', native)
            self.assertIn('"channels": 8', (dst / 'configuration.json').read_text())
            self.assertFalse((dst / 'src/dma').exists(), 'must not duplicate design sources')
            with self.assertRaises(FileExistsError):
                configuration.project(dst, c)


if __name__ == '__main__':
    unittest.main()
