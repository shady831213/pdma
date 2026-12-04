#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../environment.sh"
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
printf 'PASS\n' > "$fixture/good.log"
printf 'PASS\nUVM_ERROR @ 10: observer [DATA] corrupted\n' > "$fixture/bad.log"
printf 'PASS\nUVM_ERROR scoreboard.svh(31) @ 10: observer [DATA] corrupted\n' > "$fixture/location.log"
printf 'PASS\nUVM_FATAL : 1\n' > "$fixture/summary.log"
printf 'PASS\nError-[DUT] assertion failed\n' > "$fixture/compiler.log"
printf 'PASS\nFatal: checker rejected result\n' > "$fixture/fatal.log"
printf 'PASS\nAssertion data_owned failed\n' > "$fixture/assertion.log"
pdma_check_log "$fixture/good.log" PASS
for name in bad location summary compiler fatal assertion; do
    if pdma_check_log "$fixture/$name.log" PASS; then
        printf 'Misleading success accepted: %s\n' "$name" >&2; exit 1
    fi
done
pdma_new_run "$fixture/run"
if pdma_new_run "$fixture/run" 2>/dev/null; then
    printf 'Stale output accepted\n' >&2; exit 1
fi
# Hold the first leaf creation until both callers have passed their initial check.
for id in 1 2; do (
    mkdir() {
        if [[ ${!#} == "$fixture/shared" ]]; then
            : > "$fixture/ready-$id"
            local deadline=$((SECONDS + 5))
            until [[ -f $fixture/ready-1 && -f $fixture/ready-2 ]]; do
                ((SECONDS < deadline)) || return 2
                sleep 0.01
            done
        fi
        command mkdir "$@"
    }
    if pdma_new_run "$fixture/shared" 2>/dev/null; then echo owner; else echo rejected; fi
) > "$fixture/result-$id" & done
wait
[[ $(grep -hx owner "$fixture"/result-* | wc -l) == 1 ]]
[[ $(grep -hx rejected "$fixture"/result-* | wc -l) == 1 ]]
printf 'PDMA_FLOW_TEST_PASS\n'
