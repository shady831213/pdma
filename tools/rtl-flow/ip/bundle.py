"""Transport opted-in resource directories from Veryl's resolved metadata v2.

This does not resolve dependencies or select compilation units. Veryl owns both.
An entry's containing directory is its resource bundle; paths remain relative.
"""
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys


def projects(metadata):
    if metadata.get("format_version") != 2:
        raise ValueError("require Veryl metadata format 2")
    root = metadata["root"]
    result = [{**root, "id": "root"}, *metadata["dependencies"]]
    names, identities = set(), set()
    for project in result:
        name = project["name"]
        if not re.fullmatch(r"[A-Za-z_][A-Za-z_0-9]*", name):
            raise ValueError("invalid provider name")
        if name in names or project["id"] in identities:
            raise ValueError("duplicate resolved provider identity")
        names.add(name)
        identities.add(project["id"])
    return sorted(result, key=lambda item: item["id"])


def resource_path(root, name):
    relative = PurePosixPath(name)
    if relative.is_absolute() or ".." in relative.parts or not relative.parts:
        raise ValueError("resource must stay inside its package")
    file = root / relative
    if not file.is_file() or file.resolve() != file:
        raise ValueError("missing or symlinked package resource")
    return file


def resources(project):
    settings = project.get("metadata", {}).get("rtl_flow")
    if settings is None:
        return None
    root = Path(project["local_path"]).resolve()
    selected = {resource_path(root, name) for name in settings.get("files", [])}
    entry = settings.get("entry")
    if entry is not None:
        script = resource_path(root, entry)
        if script.parent == root:
            raise ValueError("entry must be inside a package resource directory")
        for path in script.parent.rglob("*"):
            if path.is_symlink() or not (path.is_file() or path.is_dir()):
                raise ValueError("resource tree must contain ordinary files/directories")
            if path.is_file():
                selected.add(path)
    if not selected:
        raise ValueError("declare a resource entry or files")
    return {"root": root, "entry": entry, "files": sorted(selected)}


def word(value):
    """A literal Tcl word, never executable substitution from a path/name."""
    value = str(value)
    for char in ('\\', '$', '[', ']', '"'):
        value = value.replace(char, '\\' + char)
    return '"' + value.replace('\n', '\\n').replace('\r', '\\r') + '"'


def bundle(entries, output):
    # Validate everything before creating an output; failed validation leaves no
    # apparently usable partial resource manifest.
    selected = [(p, resources(p)) for p in entries]
    if output.exists():
        raise ValueError("refusing to overwrite resource bundle")
    output.mkdir(parents=True)
    records, packages = [], {}
    for index, (project, resource) in enumerate(selected):
        if resource is None:
            continue
        relative = Path("ip") / f"package_{index}"
        names = []
        for file in resource["files"]:
            name = file.relative_to(resource["root"])
            target = output / relative / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(file, target)
            names.append(str(name))
        if resource["entry"] is not None:
            records.append("[dict create name %s id %s entry %s]" % (
                word(project["name"]), word(project["id"]), word(relative / resource["entry"])))
        packages[project["name"]] = {"directory": str(relative), "files": names}
    (output / "ip").mkdir(exist_ok=True)
    (output / "ip-manifest.tcl").write_text("return [list " + " ".join(records) + "]\n")
    (output / "ip-manifest.json").write_text(json.dumps(packages, indent=2) + "\n")


def inputs(entries):
    # Source identity describes compiler inputs, not their checkout/run location.
    # Logical labels are an inventory; they are not paths for sha256sum --check.
    records = {}

    def record(name, contents):
        records[name] = hashlib.sha256(contents).hexdigest()

    for project in entries:
        root = Path(project["local_path"]).resolve()
        prefix = f'{project["id"]}/{project["name"]}'
        manifest = root / "Veryl.toml"
        if manifest.is_file():
            # Native metadata retains compiler defaults and all build options.
            launcher = Path(__file__).resolve().parents[1] / "veryl.sh"
            query = subprocess.run(
                ["bash", str(launcher), "metadata", "--format", "json", "--format-version", "1"],
                cwd=root, capture_output=True, text=True, check=True,
                env=dict(os.environ, GIT_MASTER="1"),
            )
            config = json.loads(query.stdout)
            sources = config.get("build", {}).get("sources", ["."])
            for index, source in enumerate(sources):
                directory = root / source
                files = [directory] if directory.is_file() else sorted(directory.rglob("*.veryl"))
                for file in files:
                    name = file.name if directory.is_file() else str(file.relative_to(directory))
                    record(f"{prefix}/source-{index}/{name}", file.read_bytes())
            config.setdefault("build", {})["sources"] = [f"source-{i}" for i in range(len(sources))]
            record(f"{prefix}/Veryl.config.json",
                   json.dumps(config, sort_keys=True, separators=(",", ":")).encode())
        lock = root / "Veryl.lock"
        if lock.is_file():
            record(f"{prefix}/Veryl.lock", lock.read_bytes())
        resource = resources(project)
        if resource:
            for file in resource["files"]:
                record(f"{prefix}/resource/{file.relative_to(root)}", file.read_bytes())
    for name, digest in sorted(records.items()):
        print(f"{digest}  {name}")


def main():
    mode, source, *arguments = sys.argv[1:]
    if mode == "copy" and len(arguments) == 1:
        source, target = Path(source), Path(arguments[0])
        if any((target / name).exists() for name in ("ip", "ip-manifest.tcl", "ip-manifest.json")):
            raise ValueError("refusing to replace inherited package resources")
        shutil.copytree(source / "ip", target / "ip")
        for name in ("ip-manifest.tcl", "ip-manifest.json"):
            shutil.copyfile(source / name, target / name)
        return
    if (mode == "locate" and len(arguments) == 2) or (mode == "checkers" and len(arguments) == 1):
        root = Path(source).resolve()
        package = json.loads((root / "ip-manifest.json").read_text())[arguments[0]]
        if mode == "locate":
            names = [arguments[1]]
            if names[0] not in package["files"]:
                raise ValueError("undeclared package resource")
        else:
            names = [name for name in package["files"]
                     if name.startswith("verification/") and name.endswith(".sv")]
            if not names:
                raise ValueError("package declares no verification sources")
        for name in names:
            print(resource_path(root, str(Path(package["directory"]) / name)))
        return
    entries = projects(json.loads(Path(source).read_text()))
    if mode == "bundle" and len(arguments) == 1:
        bundle(entries, Path(arguments[0]))
    elif mode == "inputs" and not arguments:
        inputs(entries)
    else:
        raise ValueError("usage: bundle.py bundle METADATA NEW_OUTPUT | inputs METADATA")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        print(f"IP_RESOURCE: {error}", file=sys.stderr)
        sys.exit(2)
