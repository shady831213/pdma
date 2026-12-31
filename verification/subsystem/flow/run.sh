#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
source "$root/tools/rtl-flow/environment.sh"
prepared=$(realpath "${1:?Usage: run.sh PREPARED BUILD NEW_RUN boot|control|permissions|publication|quiesce_ports|quiesce_drain|quiesce_wait|mailbox|dma|throughput|throughput_stalled|lifecycle|ownership|vf_dma|vf_peer|vf_concurrent|contexts|context_fault|context_abort|context_fatal|channel_error|fatal|fatal_drain|fatal_release [--seed N] [--clocks fixed|tied|random|target] [--random-heap | --heap BASE SIZE]}")
build=$(realpath "${2:?missing simulator build}")
output=$(realpath -m "${3:?missing run directory}")
test=${4:?expected test name}
pdma_environment verification
check_inputs() {
    (cd "$prepared" && sha256sum --check --status software.sha256)
    (cd "$build" && sha256sum --check --status inputs.sha256)
    cmp "$prepared/libpdma_dpi.a" "$build/libpdma_dpi.a"
    cmp "$prepared/subsystem_binding.svh" "$build/subsystem_binding.svh"
    cmp "$prepared/control.sv" "$build/control.sv"
    cmp "$prepared/rtl/snapshot.sha256" "$build/snapshot.sha256"
}
check_inputs
image=firmware
if [[ $test == mailbox ]]; then image=mailbox; fi
if ! "$prepared/cosim" "$output" "$build/simv" "$prepared/iss" "$prepared/$image.elf" \
    "$test" "$(<"$build/contexts")" "${PDMA_SUBSYSTEM_TIMEOUT:-120}" "${@:5}"; then
    # A simulator failure also disconnects the ISS. Show the original
    # diagnostic even if the supervisor reaps the hart first.
    for log in "$output/rtl.log" "$output/iss.log"; do
        if [[ -f "$log" ]]; then
            grep -m1 -A1 -E 'firmware mailbox exit|^UVM_(FATAL|ERROR) |^Fatal:|panicked at' "$log" >&2 || true
        fi
    done
    exit 1
fi
if [[ $test != permissions && $test != publication && $test != quiesce_ports ]]; then
    pdma_check_log "$output/iss.log" PDMA_ISS_COMPLETE
fi
pdma_check_log "$output/rtl.log" "PDMA_${test^^}_COMPLETE"
case "$test" in
    mailbox) grep -q '^PDMA_RPC_OK ' "$output/rtl.log" ;;
    dma) grep -q '^PDMA_SHARED_COPY_OK ' "$output/rtl.log" ;;
    channel_error) grep -qx "PDMA_CHANNEL_ERROR_OK errors=2 requests=6" "$output/rtl.log" ;;
    fatal) grep -qx "PDMA_FATAL_RECOVERY_OK episodes=3 requests=18" "$output/rtl.log" ;;
    fatal_drain) grep -Eq "^PDMA_FATAL_DRAIN_OK busy_reads=[1-9][0-9]* requests=6$" "$output/rtl.log" ;;
    fatal_release) grep -Eq "^PDMA_FATAL_RELEASE_OK busy_reads=[1-9][0-9]* requests=8$" "$output/rtl.log" ;;
    ownership) grep -qx "PDMA_OWNERSHIP_OK drains=3 requests=9" "$output/rtl.log" ;;
    throughput|throughput_stalled)
        for direction in read write; do
            grep -Eq "\[COPY_THROUGHPUT\] bytes=[1-9][0-9]* direction= *$direction .* bubbles=0 " "$output/rtl.log"
        done
        if [[ $test == throughput_stalled ]]; then grep -qx PDMA_PF_STALL_OK "$output/rtl.log"; fi
        ;;
    vf_dma) grep -Eq "^PDMA_VF_DMA_OK busy_reads=[1-9][0-9]* drains=2 requests=4$" "$output/rtl.log" ;;
    vf_peer) grep -qx "PDMA_VF_PEER_OK pf_irq=1 vf_irq=1 requests=4" "$output/rtl.log" ;;
    vf_concurrent) grep -qx "PDMA_VF_CONCURRENT_OK pf_irq=2 vf_irq=2 requests=4" "$output/rtl.log" ;;
    context_fault) grep -qx "PDMA_CONTEXT_FAULT_OK faults=3 resumed=2 discarded=1 requests=16" "$output/rtl.log" ;;
    context_abort) grep -qx "PDMA_CONTEXT_ABORT_OK requests=10" "$output/rtl.log" ;;
    context_fatal) grep -Eq "^PDMA_CONTEXT_FATAL_OK pending=[1-9][0-9]* busy_reads=[1-9][0-9]* requests=12$" "$output/rtl.log" ;;
    contexts) grep -Eq "^PDMA_CONTEXTS_OK copies=2 denied_reads=[1-9][0-9]* denied_writes=[1-9][0-9]* requests=23$" "$output/rtl.log" ;;
    lifecycle)
        grep -Eq '^PDMA_DRAIN_OK channel=1 busy_reads=[1-9][0-9]*$' "$output/rtl.log"
        grep -qx 'PDMA_REGRANT_OK channel=1 drains=3 requests=7' "$output/rtl.log"
        ;;
esac
for severity in ERROR FATAL; do
    grep -Eq "^UVM_${severity}[[:space:]]*:[[:space:]]*0[[:space:]]*$" "$output/rtl.log"
done
check_inputs
grep '^PDMA_PF_HEAP ' "$output/rtl.log" > "$output/heap.txt"
printf '%q ' "$test" "${@:5}" > "$output/scenario.txt"
cp "$prepared/platform.toml" "$prepared/software.sha256" "$build/inputs.sha256" "$output/"
echo "PDMA_SUBSYSTEM_PASS $test"
