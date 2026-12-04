"""Bind a completed waiver proof to the hardware, its checks and the proof program."""
from hashlib import sha256
import json
from pathlib import Path
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / 'tools/rtl-flow'))
from snapshot_sources import identity, write_filelist


def inputs(snapshot, program):
    sources = [HERE / (program + '.py'), Path(__file__), HERE.parents[2] / 'tools/rtl-flow/snapshot_sources.py']
    if program != 'register_credit':
        sources.append(HERE / 'induction.py')
    return {'hardware': identity(snapshot),
            'program': {p.name: sha256(p.read_bytes()).hexdigest() for p in sources}}


def complete(output, binding, results):
    (output / 'result.json').write_text(json.dumps({**binding, 'checks': results}, indent=2) + '\n')


def content_digest(checks):
    return sha256(json.dumps(checks, sort_keys=True, separators=(',', ':')).encode()).hexdigest()
