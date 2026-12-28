"""One profile must determine RTL, verification and implementation geometry."""
import importlib.util
import os
from pathlib import Path
import subprocess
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

    def test_register_ports_select_native_pin_lists(self):
        for axi in (4, 5):
            for ports in (1, 2):
                with self.subTest(axi=axi, ports=ports), tempfile.TemporaryDirectory() as tmp:
                    values = configuration.resolve({'memory_axi_version': axi, 'register_ports': ports})
                    dst = Path(tmp) / 'project'
                    configuration.project(dst, values)
                    manifest = tomlkit.loads((dst / 'Veryl.toml').read_text())
                    self.assertEqual(configuration.top_configuration(manifest['build']['sources']), (axi, ports))
                    self.assertEqual('`define PDMA_SPLIT_CFG' in (dst / 'configuration.svh').read_text(), ports == 2)
        with self.assertRaises(ValueError):
            configuration.resolve({'register_ports': 3})

    def test_dependent_parameters_cannot_diverge(self):
        for extra in ({'rows': 33}, {'burst_bytes': 64}, {'slot_bits': 4}, {'typo': 1}):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                configuration.resolve(extra)

    def test_illegal_profiles_fail_before_tools(self):
        for extra in ({'channels': 0}, {'channels': 9}, {'slots': 0}, {'register_bits': 16},
                      {'memory_bits': 96}, {'memory_bits': 1024}, {'memory_bits': 2048},
                      {'read_outstanding': 0},
                      {'write_outstanding': False}, {'request_depth': 3}, {'receipt_depth': 1},
                      {'burst_beats': 257}, {'memory_bits': 32, 'burst_beats': 1}):
            with self.subTest(extra=extra), self.assertRaises(ValueError):
                configuration.resolve(extra)

    def test_managed_eight_channel_wide_profile(self):
        profile = SOURCE.parents[1] / 'profiles/managed-8ch-512.json'
        with patch.dict(os.environ, {}, clear=True):
            c = configuration.selected(profile)
        self.assertEqual((c['channels'], c['register_ports'], c['register_bits']), (8, 2, 64))
        self.assertEqual((c['memory_axi_version'], c['atomic32'], c['atomic64']), (5, 1, 1))
        self.assertEqual((c['memory_bytes'], c['rows'], c['row_bits']), (64, 64, 4096))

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
                native = tomlkit.loads((dst / 'Veryl.toml').read_text())
                roots = list(map(Path, native['build']['sources']))
                self.assertEqual([p.name for p in roots if (p / 'configured.veryl').is_file()],
                                 [f'axi{version}'])
                self.assertFalse(list(dst.rglob('*.veryl')))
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
                    native = tomlkit.loads((dst / 'Veryl.toml').read_text())
                    for bits, enabled in ((32, a32), (64, a64)):
                        self.assertEqual(native['properties'][f'atomic{bits}'], enabled)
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
            source = configuration.ROOT / 'rtl/Veryl.toml'
            native = tomlkit.loads(source.read_text())
            native['build']['sources'] = ['src', '../shared cells', str(root / 'external'), str(root / 'integration/dma/axi5')]
            native['metadata'] = {'fixture': {'sources': ['leave here']}}
            (rtl / 'Veryl.toml').write_text(tomlkit.dumps(native))
            with patch.object(configuration, 'ROOT', root):
                dst = root / 'project'
                configuration.project(dst, configuration.resolve({'memory_axi_version': 4}))
                generated = tomlkit.loads((dst / 'Veryl.toml').read_text())
                self.assertEqual(list(map(Path, generated['build']['sources'])), [
                    rtl / 'src', root / 'shared cells', root / 'external', root / 'integration/dma/axi4'])
                self.assertEqual(generated['metadata']['fixture']['sources'], ['leave here'])

    def test_manifest_selects_real_sources_and_types(self):
        with tempfile.TemporaryDirectory() as tmp:
            dst = Path(tmp) / 'project'
            c = configuration.resolve({'channels': 8, 'register_bits': 64, 'memory_bits': 128, 'slots': 3})
            configuration.project(dst, c)
            native = tomlkit.loads((dst / 'Veryl.toml').read_text())
            self.assertEqual(dict(native['properties']),
                             {key: c[key] for key in configuration.default_manifest()['properties']})
            self.assertIn('"channels": 8', (dst / 'configuration.json').read_text())
            self.assertFalse(list(dst.rglob('*.veryl')), 'the profile must not generate or copy design sources')
            with self.assertRaises(FileExistsError):
                configuration.project(dst, c)

    def test_native_build_exposes_the_selected_bus(self):
        compiler = configuration.ROOT / 'tools/rtl-flow/veryl.sh'
        common_ports = {}
        for version in (4, 5):
            with self.subTest(version=version), tempfile.TemporaryDirectory() as tmp:
                project = Path(tmp) / 'project'
                configuration.project(project, configuration.resolve({'memory_axi_version': version}))
                build = subprocess.run(['bash', str(compiler), 'build', '--quiet'], cwd=project,
                                       env=dict(os.environ, GIT_MASTER='1'), capture_output=True, text=True)
                self.assertEqual(build.returncode, 0, build.stderr)
                sources = (project / 'pdma_rtl.f').read_text().splitlines()
                top, = [Path(path) for path in sources if Path(path).name == 'configured.sv']
                header, body = top.read_text().split('module pdma_rtl_DmaConfigured (', 1)[1].split(');', 1)
                self.assertRegex(header, r'\.slave\s+cfg\b')
                self.assertRegex(header, r'\.master\s+memory\b')
                self.assertEqual('awatop' in header, version == 5)
                self.assertRegex(body, r'\)\s+dma\s*\(')
                ports = [port.split() for port in header.split(',')]
                common_ports[version] = [port for port in ports if port[-1] != 'awatop']
        self.assertEqual(common_ports[4], common_ports[5])

    def test_requires_one_native_top_source(self):
        for roots in ('../integration/dma/axi5', [], ['src'], ['../integration/dma/axi4', '../integration/dma/axi5'], ['../integration/dma/axi4', '../integration/dma/axi4']):
            with self.subTest(roots=roots), self.assertRaises(ValueError):
                configuration.top_configuration(roots)


if __name__ == '__main__':
    unittest.main()
