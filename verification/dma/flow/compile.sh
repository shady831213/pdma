#!/usr/bin/env bash
set -euo pipefail
main() {
    root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
    source "$root/tools/rtl-flow/environment.sh"
    source "$root/tools/rtl-flow/process.sh"
    pdma_process_pid=
    trap pdma_stop_process EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    snapshot=$(realpath "${1:?Usage: compile.sh SNAPSHOT NEW_BUILD}")
    build=$(realpath -m "${2:?Usage: compile.sh SNAPSHOT NEW_BUILD}")
    channels=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["channels"])' "$snapshot/configuration.json")
    if [[ -n ${PDMA_CHANNEL_COUNT:-} && $PDMA_CHANNEL_COUNT != "$channels" ]]; then
        printf 'Channel override disagrees with the immutable RTL snapshot\n' >&2; exit 2
    fi
    local vip_options=("+incdir+$snapshot")
    if python3 -c 'import json,sys; c=json.load(open(sys.argv[1])); sys.exit(not any(c.get(k,0) for k in ("atomic32","atomic64")))' "$snapshot/configuration.json"; then
        vip_options+=(+define+SVT_ACE5_ENABLE)
    fi
    pdma_environment verification
    : "${SVT_COMMON_HOME:?Configure the VIP common installation}"
    : "${SVT_AMBA_HOME:?Configure the AXI VIP installation}"
    : "${JVSUK_HOME:?Configure the jarvisuk checkout}"
    : "${DESIGNWARE_HOME:?Configure the VIP installation root}"
    export JVSUK_HOME SVT_COMMON_HOME SVT_AMBA_HOME
    pdma_new_run "$build"
    python3 "$root/tools/rtl-flow/snapshot_sources.py" "$snapshot" "$build/sources.f" --quoted
    cp "$snapshot/configuration.json" "$build/configuration.txt"
    metrics=line+cond+tgl+branch+fsm+assert
    printf '%s\n' "$metrics" > "$build/coverage-metrics.txt"
    bash "$root/verification/dma_vip/dependencies/prepare-jarvisuk.sh" "$JVSUK_HOME" "$build/jarvisuk"
    export JVSUK_HOME="$build/jarvisuk"
    (cd "$snapshot" && sha256sum --check --status snapshot.sha256)
    python3 "$root/tools/rtl-flow/ip/bundle.py" checkers "$snapshot" my_common_cell > "$build/checkers.f"
    local -a checkers
    mapfile -t checkers < "$build/checkers.f"
    export PDMA_VIP_ROOT="$root/verification/dma_vip"
    export PDMA_TB_ROOT="$root/verification/dma"
    (cd "$PDMA_TB_ROOT" && find tb env tests checkers ../dma_vip -type f -print0 | sort -z | xargs -0 sha256sum) > "$build/testbench.sha256"
    if [[ -f $snapshot/simulation-only.json ]]; then
        echo 'simulation-only' > "$build/hardware.txt"
    else
        python3 "$root/tools/rtl-flow/snapshot_sources.py" "$snapshot" "$build/hardware.txt" --identity
    fi
    cd "$build"
    find "$JVSUK_HOME/src" "$JVSUK_HOME/include" "$JVSUK_HOME/interfaces" "$JVSUK_HOME/pkg" "$JVSUK_HOME/etc" \
        -type f -print0 | sort -z | xargs -0 sha256sum > "$build/jarvisuk.sha256"
    find "$SVT_COMMON_HOME/sverilog" "$SVT_AMBA_HOME/sverilog" \
        -type f -print0 | sort -z | xargs -0 sha256sum > "$build/vip.sha256"
    sha256sum "$root/tools/rtl-flow/environment.sh" "$root/tools/rtl-flow/process.sh" "$root/verification/dma/flow/compile.sh" \
        "$root/tools/rtl-flow/ip/bundle.py" \
        "$root/verification/dma_vip/dependencies/prepare-jarvisuk.sh" \
        "$root/verification/dma_vip/dependencies/jarvisuk.lock.json" \
        "$snapshot/snapshot.sha256" "$build/hardware.txt" "$build/sources.f" "$build/testbench.sha256" "$build/configuration.txt" "$build/coverage-metrics.txt" > "$build/flow.sha256"
    pdma_execute "${PDMA_COMPILE_TIMEOUT:-1200}" "$build/console.log" "${PDMA_SIM_COMPILER:-vcs}" \
        -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ns/1ps -j4 \
        "${vip_options[@]}" \
        "+define+DESIGNWARE_INCDIR=$DESIGNWARE_HOME" \
        -cm "$metrics" -cm_dir "$build/coverage.vdb" \
        -f "$build/sources.f" "${checkers[@]}" -f "$PDMA_TB_ROOT/tb/vip.f" -top pdma_vip_top \
        -Mdir="$build/csrc" -o "$build/simv" -l "$build/compile.log"
    (cd "$PDMA_TB_ROOT" && sha256sum --check --status "$build/testbench.sha256")
    sha256sum --check --status "$build/jarvisuk.sha256"
    sha256sum --check --status "$build/vip.sha256"
    sha256sum --check --status "$build/flow.sha256"
    (cd "$snapshot" && sha256sum --check --status snapshot.sha256)
    (cd "$build" && find simv simv.daidir -type f -print0 | sort -z | xargs -0 sha256sum > executable.sha256)
    printf 'PDMA_VIP_COMPILE_COMPLETE\n'
}
{ main "$@"; exit $?; }
