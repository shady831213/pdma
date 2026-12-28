#!/usr/bin/env bash
# Compile the subsystem scenarios once. The simulator runs elsewhere.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
source "$root/tools/rtl-flow/environment.sh"
source "$root/tools/rtl-flow/process.sh"
prepared=$(realpath "${1:?Usage: compile.sh PREPARED NEW_BUILD}")
snapshot="$prepared/rtl"
build=$(realpath -m "${2:?missing build directory}")
pdma_new_run "$build"
pdma_environment verification
pdma_process_pid=
trap pdma_stop_process EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
cd "$root"
(cd "$prepared" && sha256sum --check --status software.sha256)
bash verification/dma/flow/prepare-jarvisuk.sh "${JVSUK_HOME:?Configure JarvisUK}" "$build/jarvisuk"
export JVSUK_HOME="$build/jarvisuk"
cp "$prepared/"{control.sv,libpdma_dpi.a} "$build/"
(cd "$snapshot" && sha256sum --check --status snapshot.sha256)
cp "$prepared/subsystem_binding.svh" "$build/"
cp -r verification/subsystem/tb "$build/tb"
cd "$build"
cp "$snapshot/snapshot.sha256" .
(sha256sum subsystem_binding.svh control.sv libpdma_dpi.a snapshot.sha256
 find tb jarvisuk -type f -print0 | sort -z | xargs -0 sha256sum) > inputs.sha256
pdma_execute "${PDMA_COMPILE_TIMEOUT:-1200}" "$build/compile.log" "${PDMA_SIM_COMPILER:-vcs}" \
    -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ns/1ps -j4 \
    -F "$snapshot/sources.f" "+incdir+$build/tb+$build" -f "$JVSUK_HOME/etc/jvs.f" \
    control.sv tb/bus.sv tb/top.sv "$build/libpdma_dpi.a" -LDFLAGS "-lpthread -ldl -lrt -lm -lutil" \
    -top subsystem_top -Mdir="$build/csrc" -o "$build/simv"
[[ -x simv ]] && ! pdma_log_has_errors compile.log || exit 1
sha256sum --check --status inputs.sha256
(cd "$snapshot" && sha256sum --check --status snapshot.sha256)
cmp "$snapshot/snapshot.sha256" snapshot.sha256
cmp "$prepared/libpdma_dpi.a" libpdma_dpi.a
cmp "$prepared/control.sv" control.sv
cmp "$prepared/subsystem_binding.svh" subsystem_binding.svh
(find simv simv.daidir -type f -print0 | sort -z | xargs -0 sha256sum) >> inputs.sha256
echo PDMA_SUBSYSTEM_COMPILED
