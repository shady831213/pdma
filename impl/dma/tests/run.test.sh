#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
source "$root/tools/rtl-flow/environment.sh"
source "$root/tools/rtl-flow/implementation/run.sh"
out=$(realpath -m "${1:?Supply a fresh test evidence directory}")
pdma_new_run "$out"
export PDMA_DESIGN_PROFILE="$out/profile.tcl"
cat > "$PDMA_DESIGN_PROFILE" <<'TCL'
return [dict create top fixture clocks {clk {period 1 reset rst_n}} ports {} parameters [dict create COUNT $::env(PDMA_CHANNEL_COUNT)]]
TCL
export PDMA_CHANNEL_COUNT=3
mkdir "$out/source with spaces"
printf 'fixture\n' > "$out/source with spaces/design.sv"
printf '%s\n' "$out/source with spaces/design.sv" > "$out/source with spaces/sources.f"
(cd "$out/source with spaces" && sha256sum design.sv sources.f > snapshot.sha256)
for mode in success tool-failure timeout changed-input; do
    status=0
    (
        pdma_impl_prepare "$out/source with spaces" "$out/$mode"
        # Verify frozen settings remain unchanged after the selecting env changes.
        export PDMA_CHANNEL_COUNT=7
        grep -Fq 'parameters {COUNT 3}' "$pdma_output/design-profile.tcl"
        pdma_impl_capture adapter=test "case=$mode"
        case "$mode" in
            tool-failure) pdma_impl_execute 10 bash -c 'exit 7' || exit $? ;;
            timeout) pdma_impl_execute 1 sleep 30 || exit $? ;;
            changed-input) printf 'changed\n' >> design-profile.tcl ;;
        esac
    ) > "$out/$mode.log" 2>&1 || status=$?
    case "$mode" in success) expected=0 ;; tool-failure) expected=7 ;; timeout) expected=124 ;; changed-input) expected=2 ;; esac
    [[ $status == "$expected" ]] || { printf 'Unexpected status: %s %s\n' "$mode" "$status" >&2; exit 1; }
    grep -Fxq "{\"flow_exit_status\":$expected}" "$out/$mode/result.json"
    (cd "$out/$mode" && sha256sum --check --status artifacts.sha256)
done
if (pdma_impl_prepare "$out/source with spaces" "$out/success") > "$out/reuse.log" 2>&1; then
    printf 'Stale run accepted\n' >&2; exit 1
fi
(cd "$out/success" && sha256sum --check --status artifacts.sha256)
cat > "$out/fixture-tool" <<'TOOL'
#!/usr/bin/env bash
set -eu
echo PDMA_GENUS_PREPARE_COMPLETE > genus.log
for name in units.rpt applied.sdc constraint-coverage.rpt memory-inventory.tsv memory-load-pre.tsv; do
    echo output > "$name"
done
case "$CHECKPOINT" in
    empty) : > prepared.db ;;
    complete) echo checkpoint > prepared.db ;;
esac
TOOL
chmod +x "$out/fixture-tool"
for state in complete empty missing; do
    status=0
    PDMA_ENV= PDMA_GENUS_TOOL="$out/fixture-tool" PDMA_TECH_CONFIG="$out/profile.tcl" \
        CHECKPOINT="$state" PDMA_SYNTH_STAGE=prepare bash "$root/tools/rtl-flow/implementation/genus.sh" \
        "$out/source with spaces" "$out/prepare-$state" > "$out/prepare-$state.log" 2>&1 || status=$?
    if [[ $state == complete ]]; then
        [[ $status == 0 ]]
    else
        [[ $status != 0 ]]
        grep -Fxq 'Missing or empty synthesis output: prepared.db' "$out/prepare-$state.log"
    fi
done
cat > "$out/static-tool" <<'TOOL'
#!/usr/bin/env bash
set -eu
if [[ $1 == -id ]]; then echo fixture; exit 0; fi
if [[ -f static-review.tcl ]]; then
    echo 'PDMA_STATIC_REVIEWED check=cdc' > analysis.log
    echo review > reviewed.rpt
else
    echo 'PDMA_STATIC_CLEAN check=cdc' > analysis.log
fi
for report in raw.rpt clock-reset.rpt; do echo report > "$report"; done
: > unresolved.rpt
case "$FINDINGS" in
    clean) echo 'raw=0 reviewed=0 unresolved=0' > finding-counts.txt ;;
    reviewed) echo 'raw=1 reviewed=1 unresolved=0' > finding-counts.txt ;;
    unresolved) echo 'raw=1 reviewed=0 unresolved=1' > finding-counts.txt ;;
    missing-report) rm unresolved.rpt; echo 'raw=0 reviewed=0 unresolved=0' > finding-counts.txt ;;
esac
TOOL
chmod +x "$out/static-tool"
for state in missing missing-report unresolved clean; do
    status=0
    PDMA_ENV= PDMA_STATIC_TOOL="$out/static-tool" PDMA_STATIC_REVIEW= FINDINGS="$state" \
        bash "$root/tools/rtl-flow/implementation/crossings.sh" "$out/source with spaces" \
        "$out/static-$state" cdc > "$out/static-$state.log" 2>&1 || status=$?
    if [[ $state == clean ]]; then [[ $status == 0 ]]; else [[ $status != 0 ]]; fi
done
# Two lists over identical files must give distinct reviewed RTL identities.
for order in forward reverse; do
    snap="$out/$order sources"
    mkdir "$snap"
    printf 'module a; endmodule\n' > "$snap/a.sv"
    printf 'module b; endmodule\n' > "$snap/b.sv"
    files=(a.sv b.sv)
    if [[ $order == reverse ]]; then files=(b.sv a.sv); fi
    printf '%s\n' "${files[@]}" > "$snap/sources.f"
    (cd "$snap" && sha256sum a.sv b.sv sources.f > snapshot.sha256 && sha256sum a.sv b.sv > design.sha256)
    PDMA_ENV= PDMA_STATIC_TOOL="$out/static-tool" PDMA_STATIC_REVIEW="$out/profile.tcl" FINDINGS=reviewed \
        bash "$root/tools/rtl-flow/implementation/crossings.sh" "$snap" "$out/order-$order" cdc > "$out/order-$order.log" 2>&1
done
if cmp -s "$out/order-forward/review-inputs.tcl" "$out/order-reverse/review-inputs.tcl"; then
    echo 'Static review did not distinguish the HDL compilation orders' >&2; exit 1
fi
cat > "$out/map-tool" <<'TOOL'
#!/usr/bin/env bash
set -eu
for artifact in area.rpt qor.rpt timing.rpt clocks.rpt timing-coverage.rpt cdc-timing.tsv power.rpt library-policy.tsv \
    references.rpt design-rules.rpt copy.v copy.db memory-budgets.tsv memory-static-pins.tsv memory-load-post.tsv \
    memory-qualification.txt mapped.db mapped-timing.rpt mapped-qor.rpt units.rpt applied.sdc constraint-coverage.rpt \
    memory-inventory.tsv memory-load-pre.tsv; do echo fixture > "$artifact"; done
sha256sum mapped.db mapped-timing.rpt mapped-qor.rpt inputs.sha256 > mapped.sha256
echo PDMA_GENUS_REPORTS_COMPLETE > genus.log
echo PDMA_GENUS_SETUP_TARGET_MET >> genus.log
echo '{"worst_setup_slack_ps":0,"setup_target_met":true}' > timing-status.json
echo '{"passed":true}' > cdc-timing-status.json
case "$TIMING" in
    slack) echo '{"worst_setup_slack_ps":-1,"setup_target_met":true}' > timing-status.json ;;
    cdc) echo '{"passed":false}' > cdc-timing-status.json ;;
    marker) echo PDMA_GENUS_SETUP_TARGET_NOT_MET >> genus.log ;;
esac
TOOL
chmod +x "$out/map-tool"
for state in slack cdc marker met; do
    status=0
    PDMA_ENV= PDMA_GENUS_TOOL="$out/map-tool" PDMA_TECH_CONFIG="$out/profile.tcl" TIMING="$state" \
        PDMA_SYNTH_STAGE=map bash "$root/tools/rtl-flow/implementation/genus.sh" "$out/source with spaces" \
        "$out/map-$state" > "$out/map-$state.log" 2>&1 || status=$?
    if [[ $state == met ]]; then [[ $status == 0 ]]; else [[ $status != 0 ]]; fi
done
printf '{}\n' > "$out/source with spaces/simulation-only.json"
if (pdma_impl_prepare "$out/source with spaces" "$out/instrumented") > "$out/instrumented.log" 2>&1; then
    printf 'Simulation-only snapshot accepted for implementation\n' >&2; exit 1
fi
grep -Fxq 'Simulation-only instrumentation cannot qualify implementation' "$out/instrumented.log"
printf 'PDMA_IMPLEMENTATION_RUN_TEST_PASS\n'
