#!/usr/bin/env bash
set -euo pipefail
main() {
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
source "$root/tools/rtl-flow/environment.sh"
build=$(realpath "${1:?Usage: regression.sh BUILD NEW_RUN [--qualification | SEEDS...]}")
run=$(realpath -m "${2:?Usage: regression.sh BUILD NEW_RUN [--qualification | SEEDS...]}")
shift 2
jobs=${PDMA_JOBS:-4}
[[ $jobs =~ ^[1-9][0-9]{0,3}$ ]] || { printf 'PDMA_JOBS must be in 1..9999\n' >&2; exit 2; }
clock_mode=${PDMA_CLOCK_MODE:-random}
[[ $clock_mode == random || $clock_mode == fixed || $clock_mode == target ]] || {
    printf 'PDMA_CLOCK_MODE must be random, fixed or target\n' >&2; exit 2;
}
suite=${PDMA_SUITE:-dut}
schedule=$(python3 "$root/verification/dma/flow/regression_plan.py" "$build" "$@")
pdma_new_run "$run"
awk '{print $1, $2}' <<< "$schedule" > "$run/plan.txt"
awk '!seen[$1]++ {print $1}' "$run/plan.txt" > "$run/tests.list"
awk '!seen[$2]++ {print $2}' "$run/plan.txt" > "$run/seeds.list"
printf 'jobs=%s\n' "$jobs" > "$run/configuration.txt"
printf 'clock_mode=%s\n' "$clock_mode" >> "$run/configuration.txt"
printf 'suite=%s\n' "$suite" >> "$run/configuration.txt"
if [[ $suite == dut ]]; then printf 'mutation_receipt=rejection.sha256\n' >> "$run/configuration.txt"; fi
: > "$run/results.txt"
pids=() names=() case_seeds=() directories=() diagnostics=() mutations=()
head=0 tail=0 failed=0
cleanup() {
    local index
    for ((index=head; index<tail; index++)); do kill -TERM "${pids[index]}" 2>/dev/null || true; done
    for ((index=head; index<tail; index++)); do wait "${pids[index]}" 2>/dev/null || true; done
}
trap cleanup EXIT
trap 'printf "PDMA_REGRESSION_INTERRUPTED\n" >> "$run/results.txt"; exit 130' INT
trap 'printf "PDMA_REGRESSION_INTERRUPTED\n" >> "$run/results.txt"; exit 143' TERM
collect() {
    local index=$head status=0 verdict=FAIL log simulation_status=
    wait "${pids[index]}" || status=$?
    log=${directories[index]}/simulation.log
    if [[ -z ${diagnostics[index]} ]]; then
        if ((status==0)); then verdict=PASS; fi
        printf '%s test=%s seed=%s\n' "$verdict" "${names[index]}" "${case_seeds[index]}" >> "$run/results.txt"
    else
        if [[ -f ${directories[index]}/status.txt ]]; then
            simulation_status=$(<"${directories[index]}/status.txt")
            simulation_status=${simulation_status#simulation_exit=}
        fi
        # Timeout/launcher errors and signal exits cannot qualify as expected rejections.
        if ((status!=0)) && [[ $simulation_status =~ ^[0-9]+$ ]] && ((simulation_status<124)) && [[ -f $log ]] &&
            grep -Eq "^UVM_FATAL .*\[${diagnostics[index]}\]" "$log" &&
            ! grep -Eq '^PDMA_VIP_PASS([[:space:]]|$)' "$log"; then verdict=REJECTED; fi
        printf '%s mutation=%s diagnostic=%s\n' "$verdict" "${mutations[index]}" "${diagnostics[index]}" >> "$run/results.txt"
    fi
    if [[ $verdict == FAIL ]]; then failed=1; fi
    head=$((head + 1))
}
launch() {
    local test_name=$1 seed=$2 directory=$3 diagnostic=$4 mutation=$5
    shift 5
    if ((tail-head >= jobs)); then collect; fi
    if [[ -n $mutation ]]; then set -- "$@" "+checker_mutation=$mutation"; fi
    bash "$root/verification/dma/flow/run.sh" "$build" "$directory" "$test_name" "$seed" "+clock_mode=$clock_mode" "$@" \
        > "$run/case-$tail.log" 2>&1 &
    pids[tail]=$! names[tail]=$test_name case_seeds[tail]=$seed directories[tail]=$directory
    diagnostics[tail]=$diagnostic mutations[tail]=$mutation
    tail=$((tail + 1))
}
while read -ra entry; do
    test_name=${entry[0]} seed=${entry[1]}
    launch "$test_name" "$seed" "$run/$test_name/seed-$seed" '' '' "${entry[@]:2}" </dev/null
done <<< "$schedule"
if [[ $suite == dut ]]; then
    while read -r mutation diagnostic mutation_test; do
        launch "$mutation_test" 1 "$run/negative-$mutation" "$diagnostic" "$mutation" </dev/null
    done < "$root/verification/dma/plans/mutations.tsv"
fi
while ((head<tail)); do collect; done
if ((failed)); then printf 'PDMA_REGRESSION_FAILED\n'; exit 1; fi
printf 'PDMA_REGRESSION_COMPLETE\n'
}
{ main "$@"; exit $?; }
