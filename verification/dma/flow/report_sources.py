"""Record the native database and the exact pages consumed by closure checks."""
from hashlib import sha256
import json

from coverage_inputs import fingerprint


DMA_PAGES = ('rtl/hierarchy.txt', 'logic-holes/modinfo.txt', 'top-ports/modinfo.txt',
             'bus-ports/modinfo.txt', 'external-ports.txt', 'functional.txt')
ASSERTIONS = 'assertions/modinfo.txt'
FSM = 'fsm/modinfo.txt'
VIP = 'group-bins/grpinfo.txt'


def database_digest(report):
    merge = json.loads((report / 'merge-result.json').read_text())
    digest = fingerprint((report / 'merge/final/merged.vdb').resolve(strict=True))
    if not merge['complete'] or digest != merge['merged_fingerprint']:
        raise ValueError('Native database differs from the completed merge')
    return digest


def page_hashes(directory, pages):
    return {name: sha256((directory / name).read_bytes()).hexdigest() for name in pages}


def record(directory, database, metrics):
    pages = [*DMA_PAGES, VIP]
    if 'assert' in metrics:
        pages.append(ASSERTIONS)
    if 'fsm' in metrics:
        pages.append(FSM)
    source = {'database': database, 'pages': page_hashes(directory, pages)}
    (directory / 'report-source.json').write_text(json.dumps(source, indent=2) + '\n')


def verify(directory, database, pages):
    source = json.loads((directory / 'report-source.json').read_text())
    if (source['database'] != database or
            any(source['pages'].get(name) != h for name, h in page_hashes(directory, pages).items())):
        raise ValueError('Coverage pages do not match the completed merge')
