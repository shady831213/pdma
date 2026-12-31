#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$root"
out=$(realpath -m "${1:?Usage: snapshot.sh NEW_OUTPUT_DIRECTORY [CONTEXTS]}")
contexts=${2:-0}
profiles=impl/subsystem/profiles
bash tools/rtl-flow/snapshot.sh "$out" subsystem
config=$(python3 rtl/flow/configuration.py --profile "$profiles/reference.json" --tcl)
printf 'return [dict create %s]\n' "$config" > "$out/configuration.tcl"
PDMA_RTL_CONFIGURATION="$out/configuration.tcl" tclsh "$profiles/reference.tcl" "$contexts" > "$out/reference.tcl"
(cd "$out" && sha256sum configuration.tcl reference.tcl >> snapshot.sha256)
