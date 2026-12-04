#!/usr/bin/env bash
# Isolate the real mailbox/type instantiation without abstracting its state.
set -euo pipefail
main() {
    root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)
    source "$root/tools/rtl-flow/environment.sh"
    snapshot=$(realpath "${1:?Usage: mailbox.sh DUT_SNAPSHOT NEW_PROOF}")
    out=$(realpath -m "${2:?Supply a fresh proof output directory}")
    (cd "$snapshot" && sha256sum --check --status snapshot.sha256)
    pdma_new_run "$out"
    mkdir "$out/snapshot"
    cp "$root/impl/dma/tests/vc/mailbox.sv" "$out/snapshot/"
    python3 "$root/tools/rtl-flow/ip/bundle.py" copy "$snapshot" "$out/snapshot"
    python3 "$root/tools/rtl-flow/snapshot_sources.py" "$snapshot" "$out/snapshot/sources.f" --copy
    printf '%s\n' "mailbox.sv" >> "$out/snapshot/sources.f"
    mapfile -t sources < "$out/snapshot/sources.f"
    (cd "$out/snapshot" && {
        sha256sum sources.f ip-manifest.tcl ip-manifest.json "${sources[@]}"
        find ip -type f -print0 | sort -z | xargs -0 -r sha256sum
    } > snapshot.sha256)
    export PDMA_DESIGN_PROFILE="$root/impl/dma/tests/vc/mailbox-profile.tcl"
    # Preserve the raw structural verdict: proof diagnostics are not a waiver.
    exec bash "$root/tools/rtl-flow/implementation/crossings.sh" "$out/snapshot" "$out/check" cdc-formal
}
{ main "$@"; exit $?; }
