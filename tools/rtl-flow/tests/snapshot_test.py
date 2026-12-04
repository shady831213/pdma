"""Run tool file-list resolution after moving a snapshot away from its producer."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOL = Path(__file__).resolve().parents[1] / 'snapshot_sources.py'


class SnapshotFileList(unittest.TestCase):
    def test_relocate_and_consume_verified_files_in_order(self):
        for absolute in (True, False):
            with self.subTest(legacy=absolute), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                original = root / 'old'
                original.mkdir()
                names = ('pkg.sv', 'top.sv')
                for name in names:
                    (original / name).write_text(name)
                (original / 'sources.f').write_text(''.join(
                    str(original / name if absolute else name) + '\n' for name in names))
                (original / 'snapshot.sha256').write_text(''.join(
                    hashlib.sha256((original / name).read_bytes()).hexdigest() + '  ' + name + '\n'
                    for name in (*names, 'sources.f')))
                moved = original.rename(root / 'moved')
                args = [sys.executable, str(TOOL), str(moved), str(root / 'tool.f')]
                subprocess.run(args, check=True)
                entries = (root / 'tool.f').read_text().splitlines()
                self.assertEqual([Path(item).read_text() for item in entries], list(names))
                (moved / names[0]).write_text('other RTL')
                self.assertNotEqual(subprocess.run(args, capture_output=True).returncode, 0)


if __name__ == '__main__':
    unittest.main()
