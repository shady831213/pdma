# DMA implementation checks

These flows assess the DMA-only top. CPU, peripheral and subsystem implementation
remain deferred. The approved target is 12nm with Genus: core and bus clocks at
1GHz (1ns), register clock at 500MHz (2ns), with ULVT forbidden. Equal frequencies
do not establish a synchronous relationship. Library/PVT and electrical budgets
are private inputs; target frequency is not a timing-closure claim.

## Ownership and entries

| Location | Responsibility |
| --- | --- |
| `impl/dma/profiles/core.tcl` | Top parameters, clocks, port ownership, RAM inventory and coordinated cold-reset assertion |
| `impl/dma/flow/` | DMA entrypoints selecting the profile before delegating to generic adapters |
| `tools/rtl-flow/implementation/profile.tcl` | Tool-independent profile validation and traversal |
| `tools/rtl-flow/implementation/constraints-common.tcl` | Standalone clock SDC and provider/instance traversal |
| `my_common_cell::constraints/ip.tcl` | Package-owned scoped IP contracts; integration supplies clocks, hierarchy and budget |
| `tools/rtl-flow/implementation/run.sh` | Fresh run ownership, copied snapshot resources, hashes and failure receipts |
| `tools/rtl-flow/process.sh` | Shared owned-process-group teardown for simulation and implementation |
| `tools/rtl-flow/implementation/genus/` | Genus units, mapping/library policy, constraints, reports and setup gate |
| `tools/rtl-flow/implementation/memory-model.tcl` | Shared capacitance-only RAM boundary library serialization |
| `tools/rtl-flow/implementation/vc/` | VC SpyGlass constraint translation, CDC/RDC analysis and unresolved-finding gate |
| `impl/dma/reviews/{direct,split}-ports-{2,8}ch.tcl` | Source-bound CDC/RDC dispositions for the corresponding physical port profile, with both atomic widths enabled |
| `impl/dma/reviews/split-8ch-512.tcl` | CDC/RDC review for [eight channels, two 64-bit register ports and 512-bit AXI5](../../rtl/profiles/managed-8ch-512.json), with both atomic widths enabled |
| `impl/dma/reviews/direct-default-2ch.tcl`, `split-wide-3ch.tcl` | Source-bound CDC/RDC dispositions for the 2-channel direct AXI5 and 3-channel managed AXI4 profiles with atomics disabled |
| `impl/dma/reviews/dual-atomic-{2,8}ch.tcl` | Historical dispositions for the single-port core before register ownership was split |
| `impl/dma/tests/{genus,vc}/` | Backend-specific qualification fixtures; profile/runner tests remain directly under `tests/` |

The Copy profile consumes the DMA snapshot's resolved configuration, including
1..8 channels, bus widths, retained rows and queue depths. IRQ widths and RAM
geometry are derived before tool launch into an immutable `design-profile.tcl`;
the source profile is retained separately. A later environment change cannot
reinterpret a run; `PDMA_CHANNEL_COUNT` overrides belong at snapshot creation.
The profile describes the actual emitted boundary. A different top or an isolated
flow fixture uses the generic `tools/rtl-flow/implementation` adapter and selects
its own `PDMA_DESIGN_PROFILE`, without requiring a DMA configuration file.
Its profile must account for every port. Adapters
fail on missing ports, unexpected bits/directions or incomplete coverage. Genus
flattens SV interface separators; VC retains them. Neither adapter owns a second
DMA interface specification. Optional reset groups describe simultaneous
assertion only; release remains locally synchronous and independent.
Crossing entries select a resolved package provider and cell contract, with a
maximum propagation budget and their two actual domains. Package resources come
from the immutable snapshot, not the current source tree or a guessed cache path.
See [integration and constraint reuse](../../docs/rtl/constraints.md): the standalone wrapper
owns clock creation, while the reusable cell API touches only the named instance.

The profile's optional `memories` inventory names RAM provider instances, port
contracts, dimensions and clocks. Synthesis defaults to `PDMA_MEMORY_MODE=control-budget`;
`generic` retains standard-cell array mapping. Budget mode binds one
`channels * slots` by `memory_bits * burst_beats` RAM; this is
`(8 * CHANNEL_COUNT)` x 512 bits in the default profile. FIFO storage remains synthesized.
See [RAM boundary accounting](../../docs/rtl/memory-budget.md) for the generated
library, exact binding checks and the distinction between logical area and
unqualified SRAM cost. Ordinary RTL allows automatic ungrouping and boundary
optimization; RAM leaves and synchronizers retain their separate protection.

Generate an immutable source snapshot, then invoke the desired tool adapter:

```sh
bash rtl/flow/snapshot.sh "$PDMA_RUN_ROOT/snapshot"
PDMA_SYNTH_STAGE=prepare bash impl/dma/flow/genus.sh \
    "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/prepare"
bash impl/dma/flow/genus.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/map"
bash impl/dma/flow/crossings.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/cdc" cdc
bash impl/dma/flow/crossings.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/rdc" rdc
```

`prepare` validates the library, elaboration and constraints without mapping.
The default `map` stage produces the mapped database/netlist, cell-area, timing,
constraint coverage, reference identities and vectorless power reports. Power
uses explicit tool-default activity parameters (toggle rate 0.02, probability
0.5), not measured workload activity. Setup slack is read from the native timing
object in ps, rather than rounded text; negative slack fails the setup gate.
Hold, routed parasitics, clock-tree implementation, synchronizer MTBF and physical
CDC/reset timing still require separate qualification.

Both `map` and the diagnostic `mapped` mode save `mapped.db`, the top 20 setup
paths and a QoR report immediately after `syn_map`, before `syn_opt`. The
`mapped.sha256` receipt binds these files to the captured flow/source and library
identities. This preserves a useful diagnostic if optimization later times out.
`PDMA_SYNTH_STAGE=mapped` stops at that checkpoint; it does **not** run the final
timing, mapped-library, memory or CDC qualification gates and cannot establish a
PPA pass. `tests/genus/checkpoint.sh` checks the full and diagnostic modes and
restores the diagnostic database in a fresh tool process for the RAM audit.

`cdc-timing.tsv` and `cdc-timing-status.json` additionally check that every declared
mapped crossing is timed under its explicit budget, that held-payload paths remain
visible, and that synchronizer stage paths retain normal local timing. The current
0.5ns budgets are not blanket asynchronous false paths. Sync flops are preserved
after mapping; technology-specific synchronizer qualification remains separate.

### Reproducing an extra optimization pass

The [byte realignment measurements](../../verification/dma/results.md#mapped-timing-and-area-with-byte-realignment)
include extra passes on eight-channel builds. Preserve the failed run and its
negative slack. Start each pass in a fresh directory from the previous
`copy.db` or `refined.db`. Verify the input hashes and reuse the original
profile, RAM library, technology inputs and IP resources. Use the
[mapped audit](tests/genus/mapped-memory.tcl) setup through `read_db` and
`set_units`. Check the restored slack against the previous report before
optimizing.

For a nominal pass run `syn_opt` with four workers and the saved settings.
For an extra core setup margin, use the following sequence with the
positive `margin_ps` reported for that pass. Make the original technology
configuration's `clock_uncertainty` (ns) visible in the procedure.

```tcl
set_db max_cpus_per_server 4
write_sdc > restored.sdc
set_clock_uncertainty -setup [expr {$clock_uncertainty + $margin_ps / 1000.0}] [get_clocks core_clk]
# Apply any pass-specific optimization settings here.
syn_opt
check_errors extra_opt
set_clock_uncertainty -setup $clock_uncertainty [get_clocks core_clk]
report_qor > qor.rpt
report_timing -max_paths 20 > timing.rpt
write_sdc > applied.sdc
check_errors restore_clocks
write_db -all_root_attributes refined.db
```

Compare the exported constraints before and after optimization, including
the membership of each path's source and destination collections. Keep the
original I/O delays, hold checks, clock periods, exceptions and RAM load.
Run the mapped library, RAM, setup and crossing checks on the result and
again after reloading it in a second process. Require the reports to agree
and every clock group to have zero violating endpoints. Keep the original
map result separate from the extra pass.

#### Eight-channel 512-bit checkpoint

This experiment used seven passes after the initial map. Each row starts
from the preceding saved database. A margin applies only during that row's
optimization. The table records the changes to the saved settings.
Partitioning stays off from pass 4 onward.

| Pass | Extra setup margin (ps) | Settings applied before `syn_opt` |
| ---: | ---: | --- |
| 1, 2 | 0 | Nominal passes |
| 3 | 2 | `iopt_ultra_optimization true` |
| 4 | 5 | `partition_based_synthesis false`, `syn_opt_effort extreme` |
| 5 | 8 | Restrict duplication as below |
| 6 | 2 | `iopt_ultra_optimization true`, `control_logic_optimization advanced`, `syn_opt_effort high`, `iopt_sequential_duplication false`, `opt_area_recovery false` |
| 7 | 10 | `iopt_ultra_optimization true`, `syn_opt_effort high`, `opt_area_recovery default`, `control_logic_optimization basic` |

Pass 5 targets the three bits selecting the current execution channel.
The names below belong to this mapped checkpoint. Check the selection
before reuse on any other design. Unrestricted duplication also replicated
a crossing endpoint in an earlier experiment, changing the set of paths
under the payload budget. That result was discarded.

```tcl
set blocked [get_db insts -if {.name == *crossing* || .name == *_reg*}]
set grants [get_db insts -if {.name == */execution/owner_reg*}]
if {![llength $blocked] || [llength $grants] != 3} {
    error "Unexpected checkpoint instance selection"
}
set_db -quiet $blocked .iopt_allow_inst_dup false
if {[lsort -unique [get_db $blocked .iopt_allow_inst_dup]] ne "false"} {
    error "Register duplication restriction failed"
}
set_db -quiet $grants .iopt_allow_inst_dup true
set_db iopt_sequential_duplication true
set_db iopt_sequential_resynthesis false
```

#### Typed slot checkpoint

The [typed slot measurements](../../verification/dma/results.md#mapped-timing-and-area-with-typed-slot-ports)
use the same input and readback checks. The eight-channel Direct design
needed one nominal pass. For eight-channel Work/Admin with 64-bit memory,
apply these passes in order. Each pass inherits the saved settings, with
the extra margin removed before saving.

| Pass | Extra core setup margin (ps) | Settings applied before `syn_opt` |
| ---: | ---: | --- |
| 1, 2 | 0 | Nominal passes |
| 3 | 5 | `iopt_ultra_optimization true`, `partition_based_synthesis false`, `syn_opt_effort extreme` |
| 4 | 4 | Restrict duplication to the three execution selector bits as above |
| 5 | 9 | `iopt_sequential_duplication false`, `iopt_sequential_resynthesis false`, `syn_opt_effort high`, `opt_area_recovery default`, `control_logic_optimization basic` |

For eight-channel Work/Admin with 512-bit memory, replay the
[seven-pass sequence](#eight-channel-512-bit-checkpoint) from the new
initial map. Check each input slack against the preceding **new** database.
The [side-by-side results](../../verification/dma/results.md#managed-eight-channel-512-bit-setup)
record the matched passes separately from the best diagnostic result.
Both missed setup.

#### Per-channel burst limit checkpoint

For PDMA `c775d220`, use the [original package overrides](../../verification/dma/results.md#per-channel-burst-limits-2026-12-23)
and the same nominal clocks, RAM loads and crossing budgets. Start each
profile from its own initial map. The two- and three-channel builds need
no extra passes. Direct 8 × 64 needs one nominal pass.

Both eight-channel Work/Admin profiles use two nominal passes followed by
one additional pass. For 64-bit memory use pass 3 of the
[typed slot sequence](#typed-slot-checkpoint) with 5 ps extra setup margin.
For 512-bit memory use pass 3 of the
[512-bit sequence](#eight-channel-512-bit-checkpoint) with 2 ps extra margin.
Restore nominal uncertainty before saving each database and verify it again
on reload. The [measured results](../../verification/dma/results.md#mapped-setup-with-per-channel-limits)
use no path adjustments or targeted register duplication.

#### Managed drain checkpoint

The [shared cell upgrade](../../verification/dma/results.md#shared-cell-upgrade-and-managed-drain-2026-12-30)
used the standard flow at two and three channels. The eight-channel
Work/Admin build with 64-bit memory used the same three extra passes as
the per-channel burst limit checkpoint.

For Direct 8 × 64, each row starts from the preceding saved database.
Passes 1–3 follow the 64-bit Work/Admin sequence. Pass 4 uses the
selector-only duplication controls from the
[512-bit sequence](#eight-channel-512-bit-checkpoint). The advanced and
basic settings below correspond to passes 6 and 7 of that sequence.
Both disable sequential duplication and sequential resynthesis.

| Pass | Temporary setup margin | Optimization | Core slack at original constraints (ps) |
| --- | --- | --- | ---: |
| 1 | None | Nominal | −20.8 |
| 2 | None | Nominal | −18.1 |
| 3 | Core 5 ps | Extreme effort, partitioning off | −15.2 |
| 4 | Core 8 ps | Allow duplication of the three selector bits | −10.6 |
| 5 | Core 2 ps | Advanced, area recovery off | −8.1 |
| 6 | Core 10 ps | Basic, default area recovery | −7.7 |
| 7 | Core 20 ps | Advanced, area recovery off | −4.9 |
| 8 | Core 5 ps | Basic, default area recovery | −4.9 |
| 9 | Execution selector only, 25 ps | Advanced, area recovery off | −11.9 |
| 10 | None | Advanced, area recovery off | 0.0 |

At pass 8 there were 24 violating endpoints. The 20 worst paths all
began at the execution selector. Pass 9 tightened setup only from
the three original bits and their four
replicas. The critical path moved to the Copy cursor. Pass 10 rebalanced
the design at nominal constraints. Verify the selector collection against
the actual checkpoint before applying this optimization. Check that the
temporary margin reduces the reported slack by 25 ps and remove the exact
adjustment before exporting constraints, saving or measuring the design.

```tcl
set grants [get_db insts -if {.name == */execution/owner_reg*}]
if {[llength $grants] != 7 || [llength [get_db [get_db current_design] .path_adjusts]]} {
    error "Unexpected selector or existing adjustment"
}
foreach idx {0 1 2} {
    set bit [format {dma_core_datapath/execution/owner_reg[%s]} $idx]
    if {[lsearch -exact [get_db $grants .name] $bit] < 0} {error "Missing selector bit"}
}
foreach name [get_db $grants .name] {
    if {![regexp {^dma_core_datapath/execution/owner_reg\[[012]\](_SYNTHESIS_SEQ_DUP_[0-9]+)?$} $name]} {
        error "Unexpected selector instance"
    }
}
set baseline [get_db [report_timing -max_paths 1 -collection] .slack]
path_adjust -from $grants -delay -25 -setup -name owner_goal
set tighter [get_db [report_timing -max_paths 1 -collection] .slack]
if {abs($tighter - $baseline + 25) > 0.2} {error "Unexpected selector margin"}
# Apply the advanced settings from pass 5.
syn_opt
check_errors extra_opt
set adj [get_db [get_db current_design] .path_adjusts]
if {[llength $adj] != 1 || [get_db $adj .name] ne "owner_goal"} {
    error "Unexpected adjustment"
}
delete_obj $adj
if {[llength [get_db [get_db current_design] .path_adjusts]]} {error "Adjustment remains"}
```

The group reset command left the named object active in an initial trial.
We discarded that result. Require zero adjustments again after reload and
compare the complete timing constraint collections to the original map.

For Managed 8 × 512, start from its own map. Follow passes 1–6 of the
[512-bit sequence](#eight-channel-512-bit-checkpoint). For pass 7 apply
the selector-only 25 ps margin above with advanced settings. This map
has exactly the three original bits under `dma/core/datapath/execution`
and no replicas. Adapt both the expected count and the name checks.
Pass 8 uses the same advanced settings with nominal timing. Pass 9 uses
the basic settings with a temporary 10 ps core margin. Keep sequential
duplication and sequential resynthesis off in passes 7–9. The
[results](../../verification/dma/results.md#mapped-setup-with-managed-drain-2026-12-31)
still show a setup violation at the original constraints.

## Private configuration and reproducibility

See [the flow guide](../../tools/rtl-flow/flows.md) for environment injection.
Genus consumes `PDMA_TECH_CONFIG`, a trusted private Tcl file defining:

- `target_libraries`, `operating_library`, `operating_condition`;
- `time_unit=1e-9`, `capacitance_unit=1e-12`;
- `clock_uncertainty`, `transition`, `io_min`, `io_max`, `output_load` in ns/pF;
- optionally `approved_standard_cell_libraries` (otherwise the operating library).

Clock periods come from the design profile. Library units are checked separately;
Genus database/report time and capacitance use ps/fF. Mapping candidates must be
approved non-ULVT cells, and final instances are audited by actual library/cell
identity plus threshold attributes. Filename filtering alone is insufficient.
The synthetic policy tests exercise forbidden names, hidden cell/library threshold
attributes, unapproved references and empty mappings in the real tool.

Each run has fresh outputs and copied Tcl/profile/launcher inputs. The complete
launcher is parsed before starting a long command. Do not edit an active run's
copies. Input identity is rechecked at exit even after failure; `result.json`
records the flow exit status and `artifacts.sha256` inventories the retained
outputs. A tool timeout or failed report check is not a successful run. Raw logs,
private configurations, library identities and deployment data stay outside Git.
Publish only reviewed summaries without that information.

## CDC/RDC interpretation

VC SpyGlass runs against the actual emitted DUT and common cells, without a
simulation testbench or inherited waivers. RDC follows corruption through
resetless storage to observable consumers and includes asynchronous-clock paths,
primary outputs and disconnected sinks. A dedicated unsafe resetless-chain
fixture verifies this is not blanket exclusion of resetless storage. CDC and RDC
retain raw and unresolved reports; unresolved errors or warnings return failure.
See [reset/CDC obligations](../../docs/rtl/reset-cdc.md#vc-spyglass-cdcrdc-检查门槛).

The DMA core uses a register mailbox and separate FIFOs for memory traffic.
Gray-pointer decode, independent protocol credits, resetless payloads and exact
unused sinks are reviewed separately in the
[throughput review](../../docs/rtl/throughput-review.md). For the default
two-channel Direct snapshot, select the policy with both atomic widths disabled.

```sh
PDMA_STATIC_REVIEW="$PWD/impl/dma/reviews/direct-default-2ch.tcl" \
    bash impl/dma/flow/crossings.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/cdc-reviewed" cdc
```

For Direct snapshots with both atomic widths enabled, select
`direct-ports-2ch.tcl` or `direct-ports-8ch.tcl` according to channel count.
The eight-channel SG snapshot took
about 18 minutes to enumerate raw RDC paths. Set the wall-clock limit on
that invocation, for example:

```sh
PDMA_STATIC_TIMEOUT=3600 PDMA_STATIC_REVIEW="$PWD/impl/dma/reviews/direct-ports-8ch.tcl" \
    bash impl/dma/flow/crossings.sh "$PDMA_RUN_ROOT/snapshot-8" "$PDMA_RUN_ROOT/rdc-8-reviewed" rdc
```

The same policy supports `rdc`. Raw findings are reported before exceptions;
`reviewed.rpt`, `unresolved.rpt` and `finding-counts.txt` distinguish the results.
The success marker is `PDMA_STATIC_REVIEWED`, never a claim of raw zero findings.
Exact emitted RTL, source manifest, profile, constraints, analysis configuration
and tool identities must match, including shared constraints and the review engine.
Each ordinary entry matches one distinct finding by native fields. Only a proven
unconnected, no-clock sink may group reset-source paths at that exact endpoint;
the source identity, sink fields and expected distinct-match count are checked.
This rule cannot cover a register or primary output. Unknown findings still fail.
A changed source/configuration needs
a fresh review, not an automatically refreshed digest. No policy is selected by
default. These structural exceptions do not waive physical timing or MTBF.

`cdc-formal` additionally runs the tool's data-hold, data-loss and convergence
properties, with a 60-second limit per property and the ordinary overall timeout.
Inconclusive properties remain findings. `tests/vc/mailbox.sh DUT_SNAPSHOT NEW_PROOF`
uses the same mode on the actual register mailbox and payload types, with free
interface inputs, to separate cell invariants from whole-DMA proof complexity.
It retains the raw structural verdict; proven properties do not silently create
waivers. Formal clock/reset assumptions remain explicit in its selected profile.
An earlier whole-DUT snapshot had one inconclusive datahold property. That result
is not coverage of the new FIFO/window design; no whole-DMA formal completion is
claimed. No inconclusive/formal-error tag is accepted by the structural review.

Tool-sensitivity checks use an independent two-clock fixture: a synchronized
control passes CDC, direct unsynchronized control fails, independent-reset
corruption fails (including through resetless storage), and a bad boundary fails
before analysis. They establish flow sensitivity, not DMA correctness:

```sh
bash impl/dma/tests/run.test.sh "$PDMA_RUN_ROOT/runner-tests"
tclsh impl/dma/tests/profile.test.tcl "$PDMA_RUN_ROOT/profile-tests" "$PDMA_RUN_ROOT/snapshot"
bash impl/dma/tests/genus/genus-policy.sh "$PDMA_RUN_ROOT/policy-tests"
bash impl/dma/tests/genus/memory.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/memory-tests"
bash impl/dma/tests/genus/memory.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/memory-minimum-tests" minimum
bash impl/dma/tests/genus/mapped-memory.sh "$PDMA_RUN_ROOT/map" "$PDMA_RUN_ROOT/memory-audit"
bash impl/dma/tests/genus/genus-timing.sh "$PDMA_RUN_ROOT/map" "$PDMA_RUN_ROOT/timing-test"
bash impl/dma/tests/genus/genus-cdc.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/cdc-integration"
bash impl/dma/tests/vc/crossings.sh "$PDMA_RUN_ROOT/static-tests"
PDMA_STATIC_REVIEW="$PWD/impl/dma/reviews/direct-default-2ch.tcl" \
    bash impl/dma/tests/vc/review.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/review-tests"
```

Set `PDMA_SYNTH_TIMEOUT` in seconds for large profiles such as
[eight channels with 512-bit memory](../../rtl/profiles/managed-8ch-512.json).
The limit applies separately to synthesis and to the independent
`mapped-memory.sh` audit. Their default limits are 1,800 and 600 seconds,
respectively.

The timing test restores a verified mapped database, confirms the baseline and
deliberately tightens the core period to reject negative slack. It does not change
the design target or producer artifacts. Timed-out or interrupted implementation
and simulation jobs tear down their own process groups; failed runs retain their
input and result records.
Select the matching review with `PDMA_STATIC_REVIEW`; the 8-channel review requires
an 8-channel snapshot. A different configuration or source identity is rejected.
The review tests accept the same explicit policy override.

The review tests use the real unchanged DUT to reject stale identity, a changed
endpoint and an omitted disposition; missing coverage cannot become a pass.

The obsolete DC launcher and its single-period constraints were removed; Git
history retains that evaluation. Do not compare the old and new libraries/tools
as interchangeable area or slack measurements. Public reference flows originate from
[pcie_modeling](https://github.com/shady831213/pcie_modeling); its qualification and
waivers do not transfer to PDMA.
