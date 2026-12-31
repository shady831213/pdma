#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
snapshot=$(realpath "${1:?Usage: run.sh SNAPSHOT NEW_RUN cdc|rdc|cdc-formal|synthesis}")
run=${2:?Supply a fresh output directory}
export PDMA_DESIGN_PROFILE="$snapshot/reference.tcl"
grep -Eq '^[0-9a-f]{64}  reference\.tcl$' "$snapshot/snapshot.sha256" || {
    echo 'Use the managed reference snapshot for implementation' >&2
    exit 2
}
case ${3:-} in
    cdc|rdc|cdc-formal)
        exec bash "$root/tools/rtl-flow/implementation/crossings.sh" "$snapshot" "$run" "$3" ;;
    synthesis)
        exec bash "$root/tools/rtl-flow/implementation/genus.sh" "$snapshot" "$run" ;;
    *) echo 'Expected cdc, rdc, cdc-formal or synthesis' >&2; exit 2 ;;
esac
