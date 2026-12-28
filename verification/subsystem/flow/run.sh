#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
source "$root/tools/rtl-flow/environment.sh"
prepared=$(realpath "${1:?Usage: run.sh PREPARED BUILD NEW_RUN boot|control|permissions}")
build=$(realpath "${2:?missing simulator build}")
output=$(realpath -m "${3:?missing run directory}")
test=${4:?expected boot, control or permissions}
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
"$prepared/cosim" "$output" "$build/simv" "$prepared/iss" "$prepared/firmware.elf" \
    "$test" "${PDMA_SUBSYSTEM_TIMEOUT:-120}"
if [[ $test != permissions ]]; then
    pdma_check_log "$output/iss.log" PDMA_ISS_COMPLETE
fi
pdma_check_log "$output/rtl.log" "PDMA_${test^^}_COMPLETE"
for severity in ERROR FATAL; do
    grep -Eq "^UVM_${severity}[[:space:]]*:[[:space:]]*0[[:space:]]*$" "$output/rtl.log"
done
check_inputs
cp "$prepared/software.sha256" "$build/inputs.sha256" "$output/"
echo "PDMA_SUBSYSTEM_PASS $test"
