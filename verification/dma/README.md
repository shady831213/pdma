# DMA RTL verification

The first phase owns a DMA-only DUT testbench, VCS/UVM/VIP integration and
DMA scenarios. CPU and peripheral tests live in the [subsystem suite](../subsystem/README.md).
`tests/minimal_copy.sv` directly exercises emitted RTL with continuously running
register/core/bus clocks, real MMIO, independent memory handshakes, Copy/Fence64
completion and reset during a delayed write. It constructs descriptors with the
generated record package. Compile that package and the native generated
hardware filelist with top `MinimalCopyTest`; successful execution prints
`PDMA_MINIMAL_SV_PASS`. The bench uses generated package names and layout constants.
It is a bounded independent smoke oracle, not full protocol VIP coverage.
Normal completion comes from Fence storage. Reset checks retained W-before-AW
work, busy while B is withheld, no successor Fence, no traffic after reset finishes,
and a fresh Copy/Fence afterwards. It does not assume exactly one outstanding burst
or use a write counter as a software completion signal.
The reproducible simulator flows are in `flow/`. Deployment configuration and
raw logs stay outside version control.

Regression selection lives in [plans/](plans/). It contains the DUT and
testbench suites, checker mutations and profile-specific seed plans. The
[coverage report tools](coverage/report/) read the native databases and check
results against the reviewed points and formal evidence in [coverage/](coverage/).

The DMA bench is under `tb/`. Its `env/` assembles the [shared DMA VIP](../README.md)
with clocks, device-level control and coverage. The [device driver](env/software/device_driver.svh)
and [channel driver](../dma_vip/software/channel_driver.svh) service their respective
interrupts through MMIO. Scenarios under `tests/dut/` use the shared
[task flow](../dma_vip/flow/task_flow.svh), which calls the
[checker](../dma_vip/checking/task_checker.svh) before releasing buffers. Successful
tasks release their own buffers after Fence completion. After a stopping error
the scenario resets the affected channel before closing its task. Closing a
task does not reset a channel or wait for unrelated submissions.
The platform environment connects the AXI agents, clocks, memory and coverage
to `env.device`. This device environment builds the register model, the global
fatal IRQ service and one channel environment per physical channel. Scenarios
obtain task flows from `env.device.task_flow(channel_id)`. The software device
driver creates each channel driver once. Its channel environment uses that
same instance for IRQ service, and its task checker observes that channel.
The software device driver owns global reset and the device notification mask.
Channel reconfiguration leaves that mask intact. After global busy clears, it
invalidates every channel's software cursors/configuration state while retaining
ring allocations. A fresh task can then reconfigure any channel. Channel reset
updates only its own software state, after its own hardware acknowledgement.
Channels own persistent command/event rings; tasks separately allocate source,
destination and Fence buffers. Ring storage is released only at channel teardown.
Passive observations feed coverage and performance
collection under `env/coverage/`; they do not own task lifetime or decide completion.
The platform asserts cold reset together on the three DUT domains and both AXI
peers in `reset_phase`. Each clock group supplies its own release edge. The
active-restart scenario keeps the outstanding read's buffers allocated across
that boundary. Software reset remains a scenario operation through the channel
or device driver and must drain accepted traffic. See
[requirements](requirements.md) for scenario traceability and
[dependencies](dependencies.md) for external inputs and adapter boundaries.
Measured checkpoints and their coverage gaps are in [results](results.md).

`env/package.sv` assembles the DMA environment using `pdma_vip_pkg`.
`tests/package.sv` owns DUT scenarios and TB selftests.
Under [tests/dut/](tests/dut/), scenarios cover Copy and SG, command semantics,
channel lifecycle, context maintenance, error recovery and register access.
Shared command builders live in [the VIP software directory](../dma_vip/software/).
Scenario-only AXI observations live in `tests/support/`.
Generated contract packages live under `tb/generated/`, assembly and checker binds
remain under `tb/`, and DMA lifecycle assertions live under `checkers/`.
The software task owns payload/Fence allocation and descriptor construction;
observed results and passive coverage observations have their own data types.
The root `tests/*.sv` files are standalone oracles/instrumentation, not UVM
scenario includes; `tb/vip.f` explicitly selects the environment and scenario packages.

`tb/bindings.sv` binds package-owned passive checkers to real mailbox and FIFO ports to check retained
ownership, payload, no duplicate delivery and backpressure stability. It adds no
clock-period polling or DUT scheduling. Definitions are loaded from `my_common_cell`'s
declared snapshot resources, never from an independently selected source checkout.
`tests/cdc_custody.sv` qualifies these actual bindings, including corrupted
data, duplicate delivery, premature overwrite and broken hold negative cases:

```sh
bash verification/dma/flow/cdc-custody.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/cdc-custody"
bash verification/dma/flow/cdc-custody.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/queue-custody" queue
```

Some simulators return zero for `$fatal`; the negative gate requires the exact
fatal diagnostic and absence of the success marker. Timeout and signal exits do
not qualify. This monitor checks digital protocol invariants; static CDC/RDC and
physical timing/MTBF obligations remain separate.

Software can submit Copy followed by Fence32/64 and poll that task's memory
marker. The polling interval advances simulation time without MMIO traffic.
A following Trap lets software wait on its channel handler and read the preceding
Fence once to identify the completed task. A parked task is observed through
fault status. Scenarios with channel interrupts disabled can read the error ring
or channel fatal status directly. Each channel IRQ wire connects to a one-bit
`jvs_int_if` under its own `pdma_channel_env`; device fatal has its own one-bit
interface and IRQ environment. All handlers register local pin 0.
The snapshot profile selects 1..8 channels (default 2 for iteration). With
`"register_ports": 2` in the snapshot profile, the testbench connects a second AXI-Lite VIP, clock and
RAL map for administration. Channel drivers use the Work frontdoor. The device
driver sends resets through the Admin frontdoor. The register-port scenario
uses real AXI traffic to verify live diagnostic reads, access errors for gated
writes, and Host access while Admin writes are enabled. The split-port Copy/Fence
smoke runs first through Admin with the Work clock stopped, drains a channel
reset, then disables Admin writes and repeats the transfer through Work.
The memory oracle checks both the channel
sideband and context against task/ring allocations. Compile a separate immutable
binary for each channel count. The final qualification must include 8, with
intermediate non-power-of-two counts checked for index/reset/ownership behavior.

After configuring the local environment described in
[the flow guide](../../tools/rtl-flow/flows.md):

```sh
bash rtl/flow/snapshot.sh "$PDMA_RUN_ROOT/snapshot" rtl/profiles/default.json
bash verification/dma/flow/compile.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/build"
bash verification/dma/flow/regression.sh "$PDMA_RUN_ROOT/build" "$PDMA_RUN_ROOT/regression" --qualification
bash verification/dma/flow/coverage.sh "$PDMA_RUN_ROOT/build" "$PDMA_RUN_ROOT/regression" "$PDMA_RUN_ROOT/coverage"
```

For a full-metric report, export the individual unhit line, condition, branch,
FSM and external port-toggle points with the matching RTL snapshot:

```sh
python3 verification/dma/coverage/report/coverage_points.py "$PDMA_RUN_ROOT/coverage" "$PDMA_RUN_ROOT/snapshot" > "$PDMA_RUN_ROOT/holes.json"
```

Each row names its physical instance and outcome. Logic points include the
generated source location, FSM points the machine and edge, and port points the
bit and transition direction. The exporter checks the number of rows against
each native denominator before writing JSON. Internal toggle is summarized.
Functional bins and assertion attempts remain in the native reports. This
inventory contains raw misses and applies no waivers.

### Reproduce a reviewed regression

Select one [RTL profile](../../rtl/profiles/) per snapshot and use a fresh
run directory for each one. The example above qualifies the default profile.
`--qualification` matches the build's complete resolved configuration, then
selects the [base matrix](plans/dual-atomic.tsv) and the applicable
[atomic-disabled](plans/atomic-disabled-extra.tsv) or [managed](plans/managed-extra.tsv)
additions. It rejects unknown configurations, explicit seeds, test filters,
non-random clocks and testbench self-tests. Set `PDMA_JOBS` to limit parallelism.

| Profile | Register ports × bits | Memory | Atomic widths | Test/seed pairs |
| --- | --- | --- | --- | ---: |
| default | 1 × 32 | AXI5 64 | off | 306 |
| direct-2ch-64 | 1 × 32 | AXI5 64 | 32, 64 | 290 |
| direct-8ch-64 | 1 × 32 | AXI5 64 | 32, 64 | 451 |
| managed-2ch-64 | 2 × 32 | AXI5 64 | 32, 64 | 291 |
| managed-3ch-128 | 2 × 64 | AXI4 128 | off | 353 |
| managed-8ch-64 | 2 × 32 | AXI5 64 | 32, 64 | 451 |
| managed-8ch-512 | 2 × 64 | AXI5 512 | 32, 64 | 466 |

Each DUT run also checks nine negative controls. Only the 64-bit memory
profiles apply the 157-cycle SG span budget. To inspect the selected pairs
and scenario options before launching, run
`python3 verification/dma/flow/regression_plan.py "$PDMA_RUN_ROOT/build" --qualification`.
For exploration, omit `--qualification` to run each selected test with each
requested seed.

Run the waiver proofs on the selected snapshot. The proof runners use pyosys, Z3 and ABC as
described in [coverage holes](coverage-holes.md). A successful proof can be reused
for identical hardware and proof sources.

```sh
snap="$PDMA_RUN_ROOT/snapshot"
proofs="$PDMA_RUN_ROOT/proofs"
mkdir -p "$proofs"
for proof in register_credit register_frontend admission window_ownership; do
    python3 "verification/dma/coverage/$proof.py" "$snap" "$proofs/$proof" || exit 1
done
python3 verification/dma/coverage/report/review_axi.py --require-closure \
    "$PDMA_RUN_ROOT/coverage" > "$PDMA_RUN_ROOT/vip-review.json"
python3 verification/dma/coverage/report/review_dma.py --require-closure --proofs "$proofs" \
    "$PDMA_RUN_ROOT/coverage" "$snap" > "$PDMA_RUN_ROOT/review.json"
```

The runner writes the intended test and seed pairs to `plan.txt` before launching
simulations. The report records the plan and the regression directory. For a
campaign using a separate planned matrix or negative-control run, supply
`--plan FILE --controls DIRECTORY`. Closure checks every planned pair and all
required checker diagnostics against the same simulation build. For the current
seven hardware fingerprints it independently requires every pair and scenario
option from the checked-in matrix. A submitted plan can add tests but cannot
drop required cases.
The native merged database records the working directory, seed and command line
for each simulation. The reviewers match these records to the run ledger,
check the original design database digest, and verify the log and exit status
for every positive result at closure. Each new checker rejection has its own
`rejection.sha256` receipt. Earlier negative-control runs use the original
invocation from the native simulation database.
`generate_report.py` records the hashes of the native pages and derived summaries
with the merged database fingerprint. Archived merges can generate fresh detail
pages for review. Use a new report directory to preserve earlier evidence.

The JSON keeps raw hits and waivers separate. Closure requires the current DUT
test list, all measured functional bins including individual channel instances,
the reviewed assertion witnesses, and an explanation for every remaining code
point except internal toggle. A changed snapshot or stale waiver fails the
review. [Review scope and evidence](coverage-holes.md#how-to-read-a-reviewed-point)

The AMBA VIP report lists each port's native bin counts and thresholds, the matched request-shape crosses, and
the per-operation R/B witnesses from passing scenarios. The regression runner
enables pin tracing only for the designated tests. See [AXI protocol coverage](axi-coverage.md)
for the selection criteria, diagnostics and limits.

To exercise the review itself, run the following against a closed report. It
checks that a substituted seed, a mismatched database, a missing cross and
stale waiver evidence are rejected. The test uses temporary copies.

```sh
python3 verification/dma/coverage/report/dma_review_selftest.py "$PDMA_RUN_ROOT/coverage" "$PDMA_RUN_ROOT/snapshot" --proofs "$PDMA_RUN_ROOT/proofs"
```

Run one case with `flow/run.sh BUILD NEW_RUN TEST SEED`. The independently
selectable tests are listed in `plans/dut.list`. `PDMA_JOBS` bounds parallel runs
(default 4); `PDMA_TESTS` optionally selects a space-separated subset.
`PDMA_CLOCK_MODE=random|fixed|target` selects the ordinary clock profile. The
throughput tests explicitly select constant-period target or half-core clocks,
zero responder delay, sustained READY and sufficient VIP outstanding capacity.
Their passive callbacks measure individual payload beats and descriptor-to-Fence
latency. The batch test prepublishes four Copy/Fence pairs while disabled, then
enables once, so software cannot starve the measured command boundaries.

For a separate simulation-only latency stress snapshot:

```sh
bash verification/dma/flow/sync-latency.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/latency-snapshot"
```

Compile/run that snapshot using the same verification flows. It adds independently
seeded 0/1 destination-cycle sample delay per synchronizer instance, preserving
coherent Gray vectors. It is a digital latency test, not metastability or MTBF
qualification; implementation flows reject its simulation-only marker.
Ordinary zero-delay tests require zero payload gaps. The instrumented build still
requires uninterrupted reads, and bounds **total** write gaps by the configured
sample-delay variation plus the one-cycle fair receipt-arbitration delay, with
receiver-clock rounding. This is three bus cycles at equal clocks and five with
core at half bus frequency, not a per-burst allowance.
It permits a bounded initial elastic-buffer fill transient, never periodic loss;
gap positions, read-to-write handoff range and full-task latency are all reported.

The VIP memory responder returns early W-first notifications in zero time, as
required by its API. Address-dependent write permissions and injected failure
are applied through the actual AW-ended callback before native memory update;
the placeholder address in an early W notification is never treated as real.
The native VIP continues to own transaction assembly and memory effects.

`PDMA_SUITE=dut` is the default. Clock period/jitter selfchecks are not instantiated
in DUT runs; clock/reset integration lives in `../dma_vip/clocks/clocks.svh`. AXI protocol checks,
DUT assertions and per-source JarvisUK level monitors remain active. Each IRQ
environment registers its handler on the first `configure_phase`. The binding
survives subsequent DUT power cycles in the same simulation. JarvisUK dispatches the
ISR and queues its result. The scenario reads that result with `get_irq_result`
after the driver services the causes sampled from its channel. A Trap-only
interrupt acknowledges Trap. A stopping-error interrupt can arrive before
the diagnostic write finishes, so the ISR waits for the event or fatal status. The device
fatal scenario also waits for its own handler result and checks the fatal code
read by that handler.
Power-on reset stays in `reset_phase`. All three DUT domains and both AXI peers
see the same assertion. Each clock domain releases reset on its own clock.
The active power-cycle test checks the assertion while a payload AR is
outstanding. Software channel reset uses MMIO and must drain that transaction.

The separate `PDMA_SUITE=tb-selftest` suite contains five independently selectable
cases: clock/reset-stimulus qualification, IRQ wait success isolation, timeout cleanup,
concurrent waits and reset-thread isolation. Its minimal fixture does not construct
DMA software flows or functional coverage collectors. These results are TB
qualification, and `flow/coverage.sh` rejects them as DUT coverage inputs.
Both suites use the same bounded parallel runner:

```sh
PDMA_SUITE=tb-selftest bash verification/dma/flow/regression.sh "$PDMA_RUN_ROOT/build" "$PDMA_RUN_ROOT/tb-selftest" 1 7
```

Regression
output is separated by test and seed. Each output directory must be new; stale
output is rejected. The regression also runs deliberately corrupted
observations and requires the exact checker diagnostic: `data` / `TASK_DATA`,
`identity` and `unknown_identity` / `TASK_IDENTITY`, `missing_completion` / `TASK_TIMEOUT`, and
`duplicate_completion` / `TASK_DUPLICATE`, early Fence publication during an IRQ
error or channel fatal / `TASK_COMPLETION`, and understated or impossible fractional error progress /
`TASK_ERROR_INFO`. The latter cases run against directed error tests. It does not count these negative tests
as DUT failures or include them in coverage.
Timeouts and signal exits remain failures even if a negative run printed its
expected diagnostic. Coverage reports are emitted as text summaries with all
collected metrics; only successful positive runs enter the merge. Raw databases
remain available for detailed reporting. The generic merge helper bounds each
native invocation to 32 inputs, checks original simulation provenance through
every intermediate database and verifies that input fingerprints are unchanged.
The final report's test count may describe merged batches; `merge-result.json`
records the original source count. Summary reporting avoids the installed tool's
detailed-report failure without excluding metrics or bins. See the latest
[results](results.md) for native merge equivalence, raw coverage and reviewed waivers.

Use the following files under the coverage output to review the **entire DMA**.
Each configuration has a separate merged database and report.

| Report | Measured objects |
| --- | --- |
| `dma/rtl/hierarchy.txt` | Line, condition, branch, toggle and compiler-extracted FSM coverage for `pdma_vip_top.dut.integration.dma` and its descendants. Includes the AXI-Lite frontend, control/registers, command fetch and execution, transport, AXI endpoint, and their instantiated shared cells. The two verification-only bound checker types are excluded. |
| `dma/logic-holes/modinfo.txt` | Uncovered lines, conditions, branches and extracted FSM bins with emitted source locations. Each module page also identifies its instances. |
| `dma/fsm/modinfo.txt` | All automatically extracted machines and their individual states and transitions, including hits. Available for FSM-instrumented builds. |
| `dma/assertions/asserts.txt` | Assertions and cover properties under the DUT wrapper for assertion-instrumented builds. For the Fetch range invariant, inspect both assertion failures and the per-channel `fetch_reserved` witness. Assertion hits are reported separately from the DUT's code metrics. |
| `dma/module-ports/hierarchy.txt` | Port-only toggle across that same hierarchy, including the ports between modules. |
| `dma/top-ports/hierarchy.txt` | Direct HDL ports of the top DMA instance, including clocks, reset, interrupts, fatal and ATOP. |
| `dma/bus-ports/hierarchy.txt` | Toggle directions for each AXI-Lite and memory interface instance. The simulator attributes the modport signals to `dut.cfg`, `dut.memory` and, in the split configuration, `dut.admin_cfg` in the wrapper. |
| `dma/external-ports.txt` | External DMA port toggle, summed over the direct top ports and all configured bus interfaces. |
| `dma/functional.txt` | Task outcomes, checked Copy paths, command and SG transitions, IRQ service, and checked context maintenance outcomes. The original `report/groups.txt` also contains VIP groups. |

The `dma` row of the RTL hierarchy aggregates the descendant **instances**.
Use its child rows for diagnosis. Counts for a parent and its children overlap.
The coverage directory retains the complete run list in `regression-results.txt`.
A report can summarize the successful cases of a failing regression. Check the
run list for failures and `databases.list` for the inputs to that report.
FSM extraction depends on the elaborated state representation; inspect the
detected state variables before using the FSM score to close a requirement.
Older coverage builds have no FSM instrumentation. Unused and static port bits
remain in the measured denominator.

`pdma_burst_lengths_test` sizes aligned Copies in memory beats. It sweeps
from one beat to the smaller of the configured burst limit and the number
of full beats in 4 KiB. The task checker verifies each Fence, payload and
guard. The VIP measures which lengths actually appeared at the pins.

`pdma_read_early_protocol_error_test` requests two beats when supported.
The first returns an invalid reason with OKAY and the second is clean.
The DMA must still report device fatal. A single-beat configuration checks
the malformed terminal response alone. The responder rejects any injected
sequence longer than the observed read.

`pdma_mixed_copy_test` gives each physical channel all four source/destination
endpoint pairs with both Fence polling and Trap delivery. Each seed shuffles
the combinations, submission and collection order, and varies the two SG split
points, byte alignment, page placement, transfer size and Fence width. The
`completed_copies.checked_paths` cross samples after the Fence, payload and
guard checks. A separate per-channel IRQ covergroup samples the handler result
after its owner and cause have been checked, before the flow resolves a Trap
to the preceding task's Fence. Run the mixed test with `+PDMA_AXI_ACTIVITY`
to measure the actual memory bus ordering under that traffic.

`pdma_ring_context_lock_test` tries to change every channel's ring selector
through the register bus while enabled and again while disabled. It checks the
error response and retained value, completes channel reset, and rebinds the
rings under a different selector. A subsequent Copy and Fence must complete
using the new ring permissions.

The command-read and event-write fatal tests target every channel in turn.
On a multichannel DUT the next channel must finish a Copy and Fence before
software resets the affected channel. Software polls the command-read fatal code
and obtains the event-write fatal code from the affected channel's handler.

`pdma_wait_drain_test` leaves a dependency unsatisfied while a peer copies data,
then updates the dependency and checks the successor Fence. The maintenance
tests also compare Abort with unread, parked and executing work. In the running
Fill case the VIP withholds a write response after the command ring empties.
Abort must remain busy, and the complete Fill payload is checked after retirement.
The checked maintenance coverage pairs each terminal status with the operation
sampled at its request handshake. `pdma_maintenance_backpressure_test` holds an
Abort request valid while an earlier Drain is busy and checks both results in
order. `pdma_drain_publication_test` keeps a later, unrelated Wait pending on the
same ring as Drain completes. `pdma_contended_wait_test` releases dependencies
in descending channel order while all lower-numbered owners are still waiting.

`pdma_execution_coverage` samples changes to the stored command and SG phase
of each channel on adjacent core-clock edges. Its command bins track dispatch,
completion, Fence park/replay and diagnostic publication. Its SG bins track
endpoint selection, entry reads, decode and span handoff. Reset cleanup and SG
restart are filtered at the updating edge so that clearing or reusing a context
cannot count as ordinary progress. A parked payload can stay in the Copy
phase for many clocks. The window replay scenario checks that behavior with a
real memory fault followed by Resume and a byte-checked Fence completion.

`tb/generated/contract_records.sv` is generated directly from the contract's schema through
the public export API. Typed byte images, field accessors, enum values, sizes and
alignments replace handwritten descriptor offsets. Regenerate with
`bash tools/rtl-flow/contract/sv-records.sh --write`; use `--check` for reproducibility.
Rust codec fixtures independently check Copy/Fence images and Event decoding in
SystemVerilog.

`../dma_vip/registers/generated/register_model.sv` is the generated UVM register model. Regenerate with
`bash tools/rtl-flow/contract/uvm-registers.sh --write` and verify with `--check`. Its generator
selects the DMA roots in contract's `src/bin/uvm_regs`; its renderer is the optional
schema `UvmRegisterBackend`. SV record rendering likewise uses schema's builtin
`SvRecordBackend`. The contract wrappers own package/import/file assembly only.
The backends are supplied by registry schema 0.3.0, with no local override;
see the model [schema review record](../../model/modeling/docs/schema-export-review.md).

`tb/generated/register_layout.sv` is the separate plain-SV register metadata package set,
with no UVM dependency. Generate/check it with `bash tools/rtl-flow/contract/sv-layout.sh
--write` / `--check`. It exposes the same symbolic layouts and fixed register facts
as the Veryl packages for consumers that use SV directly. It contains no register
storage or bus implementation.

The model preserves block hierarchy and parameterized banks, for example
`registers.channels_block[i].command_block.base_reg`. Register fields have
`_field` names; register and block handles use `_reg` and `_block` to avoid language
keywords and inherited UVM methods. Build with `DmaRegisters.build(channel_count,
bus_bytes)`, then configure the root base, lock the model and bind its map.
The environment extends the VIP's native `svt_axi_reg_adapter` with
`pdma_register_adapter`. Native UVM maps split 64-bit registers into 32-bit bus
accesses; on a 64-bit AXI4-Lite port, the adapter places a 32-bit register's data
and write strobes in its addressed lane and extracts the same lane on reads.
It adds no register side effects or address routing. The old address-based
sequence and manual split-write helper are removed.

Software uses explicit frontdoor reads/writes and checks their status. Hardware
reset, Resume and IRQ side effects occur in the DUT, not through RAL mirror
updates or `uvm_reg_block.reset()`. Schema metadata does not identify all hardware
updates or W1C behavior: fields are conservatively volatile, mirror comparison
is disabled, and no side-effect policy is inferred from descriptions. Zero and
Constant resets are known; PostReset is not assigned a known HARD reset value.
This initial backend supports the DMA's little-endian register graph. Big-endian
registers, partial writable masks within a field and permission-only projected
views without a reusable layout plan fail explicitly rather than being guessed.
Application build parameters must still satisfy the schema's layout constraints.
Register descriptions and field enum constants now use shared value callbacks.
Enums appear as field-qualified class constants; collisions after name formatting
are rejected. Registers without declared fields use a whole-width RAL field as a
target representation choice. SV record unions retain byte-image accessors while
inline alternatives contribute case-qualified enum and bit metadata.

`flow/schema.sh NEW_RUN TOP PASS_MARKER SOURCE...` compiles and runs a standalone
generated-package oracle using the same deployment configuration. For the RAL
oracle, select top `pdma_uvm_regs_metadata`, marker `RAL_METADATA_PASS`, and sources
`../dma_vip/registers/generated/register_model.sv` and the contract's `tests/uvm_regs_metadata.sv`. It checks
enum constants, relocated maps, 32/64-bit buses and parameterized banks. The SV
schema's `sv_records` test can retain its standalone oracle with
`SCHEMA_SV_INLINE_FIXTURE`; its top and marker are `inline_union_metadata` and
`INLINE_UNION_PASS`. The `sv_register_layout` and `uvm_exports` tests provide
independent parameter/width oracles through `SCHEMA_SV_REGISTER_FIXTURE`,
`SCHEMA_UVM_ADDRESS_FIXTURE` and `SCHEMA_UVM_PARAMETER_FIXTURE`.
Keep generated fixtures and native run artifacts untracked.

The configuration separates the immutable RTL profile's bus widths and the AXI
burst boundary from platform heap placement, ring capacities, optional explicit ring addresses
and software polling limits. The event-boundary test places one entry across a
4 KiB boundary. It holds each AXI write response and checks that software sees
an empty ring until the complete entry is acknowledged. It then checks the
decoded identity/code/progress and the neighboring slot. The event channel
and global reset scenarios hold the last response during recovery. On multiple
channels the global test injects a peer fetch protocol error and delivers the
held response on either side of the reset request. Coverage uses allocated addresses
to classify alignment and boundary crossings.

The first decoder's bit slices are checked against the independently generated C
contract, including endpoint selectors and error-event fields. From the root:

```sh
cc -std=c11 -Wall -Wextra -Werror -fsyntax-only -Imodel/modeling/include verification/dma/tests/contract_layout.c
```

Observe AXI through VIP monitors and compare against independently derived
memory, completion, fault and reset expectations. Do not create a parallel bus
executor or require RTL arbitration to reproduce one Rust scheduling trace.
Firmware/Host execution and memory backing are testbench/platform components,
not synthesizable DMA behavior. This phase can drive ports directly; firmware or
CPU execution is not a prerequisite. Native block tests live under
[rtl/src/tests](../../rtl/src/tests/README.md).

Keep commercial runs and waves outside the repository. A report must identify sources,
parameters, tool versions, scenarios actually executed and their results;
zero tests, stale artifacts and timeouts do not establish a pass.

## DUT and environment parameters

`rtl/flow/snapshot.sh` resolves the static profile before RTL generation.
`PDMA_CHANNEL_COUNT` can override its channel count only at this step.
`flow/compile.sh` copies that snapshot configuration into `configuration.txt`;
the snapshot also supplies the DUT binding and shared environment macros.
The channel count sizes DUT channels, IRQ wiring,
per-channel handlers/checkers, software channels and the generated RAL instance.
Environment construction rejects a different channel count;
the register-access tests exercise the discovery register through RAL. Reusing a compiled
simulation does not change its channel count when the caller changes the environment
variable: generate a new snapshot and compile a new build for another count.
A conflicting override is rejected.

The profile selects register/memory data widths, burst storage and outstanding
capacities; derived geometry is not separately configurable. These are not
independent randomized TB knobs. Protocol delays, memory
outstanding limits, IRQ handling and clocks are platform stimulus settings. Clock
configuration intentionally supports target frequencies, asynchronous ratios and
jitter; they are not synthesized DUT parameters. Genus/VC consume the same
snapshot configuration for ports, memory geometry and crossing depths. See
[DMA configuration](../../docs/rtl/configuration.md).


## Optional internal timing

`+PDMA_AXI_ACTIVITY` enables a passive probe at the memory pins. It counts outstanding read and write responses, completions overtaking older addresses of another ID, switches of RID after a nonterminal R beat, and the maximum number of distinct RIDs with partially delivered bursts. The regression enables it in the multichannel Copy and reordered-B reset scenarios. Other tests can opt in.

`flow/run.sh ... +PDMA_INTERNAL_TIMING` enables the passive module in
`env/coverage/pipeline_timing.sv`, wired only by `tb/dut.sv`. It samples handshake
boundaries, matches receipts by channel/slot (including same-edge R-to-W reuse),
and reports grant/start, request ingress, return crossing and roundtrip intervals.
Its sampling processes do not run without the plusarg. Software reset does not
clear the observation's outstanding obligations; they must retire through receipts.
Cold reset during live transactions is outside the DUT integration contract.

This complements the task/VIP performance callbacks; it neither drives the DUT
nor replaces completion/data checking. See [the performance report](../../docs/rtl/performance.md)
for interval definitions, configuration and measured results. The multichannel
throughput case also reports the common first-descriptor/last-Fence window, so
per-channel payload peaks cannot be mistaken for aggregate copy bandwidth.

## Copy bandwidth matrix

Use a new output directory with the standard snapshot and verification environments.
The runner uses the managed AXI5 profile with 64-bit Work and Admin ports,
both atomic widths, eight-beat bursts and eight slots. Only the number of
channels and the memory width vary. The full matrix is 1/2/8 channels by
32/64/128/256/512 bits. Each point has its own snapshot, build and seed directories.

```sh
python3 verification/dma/flow/bandwidth.py prepare "$MATRIX"
python3 verification/dma/flow/bandwidth.py run "$MATRIX"
python3 verification/dma/flow/bandwidth.py report "$MATRIX"
```

Use `prepare` with the Veryl toolchain, `run` in the simulation environment,
and `report` with access to the same output paths. For a single point append
`--channels 8 --bits 512` to all three commands.
Independent points can run in parallel. The report rejects missing or modified
run receipts, different RTL or bench sources, and different fixed parameters.
Run from the workspace root. The performance tests select the target clocks,
zero jitter and zero additional memory delay inside the testbench.

The first seven measurements after the configuration are bus cycles. Short, long and stream use 64 B,
16 KiB and 64 KiB. SG uses 16 KiB with a segment boundary. Each includes
descriptor fetch and Fence. The offset test transfers 16 KiB from lane one
to the last lane of the destination word. Its monitor counts useful bytes
and physical beats separately, with a limit on both beat counts and the
entire descriptor-to-Fence interval. It checks every asserted write lane.
The two batch columns time all channels together
for seeds 19 and 41. The rates count copied bytes once. The report checks
that the 48 KiB increment takes exactly one cycle per extra beat and that the
stream, offset and slower batch rates all rise with each wider port. Short tasks and
SG include fixed overhead and have no proportional speedup requirement.
The VIP monitor separately checks read/write sizes, alignment, every WSTRB
and elapsed cycles, with competition measured on the R channel.
