"""Resolve the ordered HDL inputs inside an immutable RTL snapshot."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import shutil


def sources(snapshot):
    snapshot = snapshot.resolve()
    declared = {}
    for line in (snapshot / 'snapshot.sha256').read_text().splitlines():
        digest, name = line.split('  ', 1)
        declared[Path(name)] = digest
    lines = (snapshot / 'sources.f').read_text().splitlines()
    if declared.get(Path('sources.f')) != sha256((snapshot / 'sources.f').read_bytes()).hexdigest():
        raise ValueError('Unverified source list')
    seen = set()
    for line in lines:
        if line == '+define+PDMA_CDC_LATENCY_STRESS' and (snapshot / 'simulation-only.json').is_file():
            yield line
            continue
        entry = Path(line)
        # Original snapshots stored absolute filenames for these same flat copies.
        name = Path(entry.name) if entry.is_absolute() else entry
        file = snapshot / name
        if (len(name.parts) != 1 or name.suffix != '.sv' or name in seen or file.is_symlink()
                or not file.is_file() or sha256(file.read_bytes()).hexdigest() != declared.get(name)):
            raise ValueError(f'Invalid or unverified snapshot source: {line}')
        seen.add(name)
        yield file
    if not seen:
        raise ValueError('Empty HDL source list')


def identity(snapshot):
    # Review the bytes supplied to HDL tools and their configuration. Provenance
    # (including the compiler invocation and original paths) stays in the manifest.
    ordered = [(p.name, sha256(p.read_bytes()).hexdigest()) if isinstance(p, Path)
               else (p, None) for p in sources(snapshot)]
    inputs = ['compiler.txt', 'compiler-repository.txt', 'configuration.json', 'configuration.tcl',
              'configuration.svh', 'dut_binding.svh', 'ip-manifest.json', 'ip-manifest.tcl']
    inputs += sorted(str(p.relative_to(snapshot)) for p in (snapshot / 'ip').rglob('*') if p.is_file())
    descriptors = [(name, sha256((snapshot / name).read_bytes()).hexdigest()) for name in inputs]
    return sha256(json.dumps([ordered, descriptors], separators=(',', ':')).encode()).hexdigest()


def write_filelist(snapshot, target, *, copy=False, quoted=False):
    entries = list(sources(snapshot))
    lines = []
    for entry in entries:
        if isinstance(entry, str):
            lines.append(entry)
        elif copy:
            shutil.copyfile(entry, target.parent / entry.name)
            lines.append(entry.name)
        else:
            name = str(entry)
            lines.append(f'"{name}"' if quoted and any(c.isspace() for c in name) else name)
    target.write_text(''.join(line + '\n' for line in lines))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshot', type=Path)
    parser.add_argument('target', type=Path)
    parser.add_argument('--identity', action='store_true')
    parser.add_argument('--copy', action='store_true')
    parser.add_argument('--quoted', action='store_true')
    args = parser.parse_args()
    if args.identity:
        args.target.write_text(identity(args.snapshot) + '\n')
    else:
        write_filelist(args.snapshot, args.target, copy=args.copy, quoted=args.quoted)
