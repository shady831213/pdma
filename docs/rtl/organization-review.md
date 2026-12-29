# RTL and flow organization review

## Stream realignment and integration boundaries

`DirectDma` and `ManagedDma` own the external register ports. Both instantiate
`DmaCore`, which owns control, the channel-to-engine datapath and the memory
transport. The generated contract lives alongside the core. Only the AXI
endpoint interprets response codes, IDs and strobes.

The stream library maps byte spans to lanes and dense storage. DMA supplies
the boundary size, payload lifetime and response policy. The read tracker
can assemble interleaved returns by ID. The writer can replay a faulted row
from local RAM. Both use stateless lane operations because a packet shifter
with one stream of private state could not serve these two owners directly.

The common library owns slot reservation and retirement. The two pools
share handshake signals and use distinct typed ports. Clients own the
payload, its readiness and the terminal event that releases each row.

* [ChannelFetch](../../rtl/src/dma/datapath/fetch.veryl) uses a plain
  `SlotPort` with `OrderedSlotPool`. A reservation occupies a FIFO row.
  The separate fill index advances on the last fragment or a read error.
  The engine can take only a complete head. A full queue recovers capacity
  on the cycle after retirement.
* The [read](../../rtl/src/dma/memory/axi/read.veryl) and
  [write](../../rtl/src/dma/memory/axi/write.veryl) trackers use
  `SlotPortWith::<B::id_t, B::id_t>` and `KeyedSlotPool::<B::id_t>`.
  The two sidebands carry the issuing
  and returning IDs independently. Each AXI lane owns its completion rules.
* [CopyWindow](../../rtl/src/dma/datapath/execution/copy/window.veryl) uses
  `OrderedSlotCursors` directly. The tail row already records availability.
  Completed younger rows retain their slots until the head retires.
  Same-edge reuse of an occupied tail requires that exact row to retire.
  The old payload still counts toward the committed prefix on this edge.
  The window's `Occupancy` counter tracks memory transactions independently
  of row lifetime.

## DMA closeout, 2026-12-16

The published `my_common_cell` 0.4.0 and `my_generic_tech_cell` 0.2.0 still
cover the reusable transport, arbitration, tracking and RAM contracts. AXI
response reasons, channel selectors and context lifetime are DMA integration
rules. They stay here. No cell version or synthesized behavior changed.

Two tests guard the boundaries identified below. The [SG test](../../rtl/src/tests/execution/scatter_gather.veryl)
uses the same wire image to check maintenance references and actual memory
requests. Its three context IDs differ only in high bits. The [response
matrix](../../rtl/src/tests/memory/response_codes.veryl) checks all 16 response
and reason combinations for each of read, store and AtomicSwap. The separate
[atomic test](../../rtl/src/tests/memory/atomic_return.veryl) covers split data
and R/B disagreement. Named generated record fields and a DMA-local response
decoder remain opportunities for a future RTL revision.

The [regression runner](../../verification/dma/README.md#reproduce-a-reviewed-regression)
now derives each reviewed plan from the resolved build. Closure also checks the
required cases independently of the submitted plan. The bandwidth report checks
each point against the requested profile even when measuring a single width.

## DMA-core maintainability after acceptance, 2026-12-04

The [2- and 8-channel acceptance](../../verification/dma/results.md#dma-core-acceptance-2026-12-04)
qualifies commit `ecf071e883ee0fe1f5ec62815ba7efdecce6c6f9`. The findings below
concern how to change that RTL safely. The [source tree](../../rtl/src/dma/README.md)
identifies the current owners.

### Two places where a contract change needs too many edits

1. **Descriptor encoding.** The Rust contract defines the opcode and operand
   layout. The generated Veryl record packages expose extents, alignment and
   descriptions. The handwritten decoder assigns the opcode numbers again
   and selects bit ranges for validity and context references. The engine
   selects some of the same ranges for execution. A field move could make
   Drain/Abort and the running command interpret different context IDs.
   Extend record-layout generation with named field positions, widths and enum
   encodings. Use those names in DMA-local accessors for operands and context
   references. Keep reserved-bit validation, admission and retirement decisions
   with DMA. Check the generated layout against independently specified wire
   bytes, including an SG command with different source, destination and list
   contexts. This removes a reason to edit the shared engine without moving its
   grant, reset or retirement state into another controller.
   [Contract header](../../model/modeling/crates/contract/src/dma/command/header.rs) ·
   [generated layouts](../../rtl/src/dma/generated/contract.veryl) ·
   [descriptor interpretation](../../rtl/src/dma/datapath/execution/descriptor.veryl) ·
   [execution operands](../../rtl/src/dma/datapath/execution/engine.veryl)
2. **AXI return classification.** Regular reads, writes and atomic old-value reads
   separately interpret the same response code and user bits. For example,
   user value 1 reports a page fault only on an error response; on OKAY it
   indicates a protocol error. Factor this single-beat truth table and the
   fetch/engine AXI ID encoding into DMA-local functions. The read lane still
   checks RLAST and accumulates burst errors. The atomic return owner still
   waits for all required R and B responses and checks their consistency.
   Exercise the same code/user matrix on each path, including split atomic
   reads. Both the platform's fault encoding and the meaning of the ID bits
   belong to this integration.
   [Read lane](../../rtl/src/dma/memory/axi/read.veryl) ·
   [write lane](../../rtl/src/dma/memory/axi/write.veryl) ·
   [atomic return](../../rtl/src/dma/memory/axi/atomic_return.veryl)

### Shared cells used by DMA

| Cell | Public boundary | Integration and verification |
| --- | --- | --- |
| `KeyedSlotPool` ([read](../../rtl/src/dma/memory/axi/read.veryl) and [write](../../rtl/src/dma/memory/axi/write.veryl) instances) | A pool of rows shared among opaque keys. Issue allocates a free row. A lookup returns the oldest live row for its key. Retiring it leaves the order of all other keys intact. The AXI lanes own tags, payloads, beats and terminal-response decisions. | Both lanes instantiate it. The library test checks each allocation against free capacity and each lookup against insertion timestamps. It exercises depths 1, 3 and 8 over 5,000 random cycles plus directed fill, retirement, reset and drain. Substituting newest for oldest fails the ordering check. |
| Bounded index increment | The pure `IndexMath::next(index, entries)` function takes the configured count as an operand. Veryl can pass an instance parameter directly here. Specializing a package on that module parameter produced a cyclic type dependency. For a valid input (N − 1) it returns zero, otherwise it increments. | [Fetch](../../rtl/src/dma/datapath/fetch.veryl) and the [Copy window](../../rtl/src/dma/datapath/execution/copy/window.veryl) use the same function. The [channel grant cursor](../../rtl/src/dma/datapath/datapath.veryl) wraps at the configured channel count even when carried in a wider transport type. The execution grant cursor also advances on a valid grant. The library test checks every valid input at N = 1, 3 and 8. Software ring producer/consumer counters retain their full-width arithmetic. |

The AXI lanes hold `issue_valid` and `issue_key` while the pool stalls.
They write the row payload at `allocation` on an `issue_valid && issue_ready`
edge. A lookup can retire its head on the same edge if `found` was high
before the edge. A full pool makes a retired row available in the following
cycle. The existing shared
`AgeOrder` cell tracks relative age among caller-owned entries. The row pool
also owns allocation, occupancy and per-key ordering, which its consumers need.

The initial extraction candidate used the same 2- and 8-channel dual-atomic
profiles as the accepted design. Both passed the long linear Copy at 2,048
read and write beats in 2,048 cycles per direction and 2,113 cycles from
descriptor to Fence. The two-span SG case retained its 157-cycle boundary
gap. Reordered-return tests observed two partially returned read IDs and a
later B completing before an earlier B. The odd-size profile used three
channels, three prefetch entries and three Copy slots. It passed multichannel
Copy, fetch pressure and SG recovery.

The pre-extraction RTL and local candidate were mapped with the same hierarchy,
clock constraints, library selection, RAM model and synthesis settings. Both
met 1 GHz on core and bus and 500 MHz on registers with zero violating setup
endpoints. The mapped databases passed the RAM boundary audit.

| Channels | Logic area before | Logic area after | Area change | Vectorless power before / after (mW) |
| --- | ---: | ---: | ---: | ---: |
| 2 | 43,316.896 | 42,018.951 | -3.00% | 81.606 / 77.719 |
| 8 | 97,714.852 | 98,397.499 | +0.70% | 161.003 / 158.850 |

In the eight-channel map, datapath area increased by 729.723 library units
and AXI endpoint area decreased by 88.584. These are whole-design mapping
results with hierarchy optimization enabled. The estimates exclude physical
SRAM area and power. Both candidate profiles passed source-bound CDC/RDC
reviews with zero unresolved findings.

Keep the complete AXI endpoint, Copy burst window, context maintenance and
IRQ/reset decisions in PDMA. For example, [register leaf access](../../rtl/src/dma/control/registers/access.veryl)
accepts an aligned zero-strobe write even to a read-only leaf and rejects
changes to masked bits. Sharing its bus request type alone does not give
other IPs the same CSR semantics.

### Published cell integration, 2026-12-08

The [December 8 package lock](https://github.com/shady831213/pdma/blob/da9e024d175062b897bcb5e0cdfb288275e1a0ab/rtl/Veryl.lock) selects `common_cell 0.3.0` and
`tech_cell_generic 0.1.2` with my-veryl `3a83b697` and its upstream
standard library. CC and Cranelift each passed all 51 DMA native tests on
both dual-atomic profiles. Each profile also passed all 135 UVM scenarios
at seed 19 and rejected all nine checker mutations with the expected
diagnostics. The 3-channel profile with three prefetch entries and three
Copy slots passed multichannel Copy, fetch backpressure and SG recovery at
seed 41.

On both the 2- and 8-channel profiles, the 16 KiB linear Copy took 2,048
cycles for 2,048 beats in each direction and 2,113 cycles from descriptor
AR to Fence B. Two-span SG retained its 157-cycle boundary gap and its
2,512-cycle descriptor-to-Fence latency. CDC review resolved all
33 findings on each profile. RDC review resolved all
2,382 and 4,494 findings respectively.
Both reviews checked the zero-fanout sinks against elaborated connectivity.

| Channels | Mapped logic area | Change from local extraction candidate above | Vectorless power (mW) | Core / bus / register setup slack (ps) |
| --- | ---: | ---: | ---: | ---: |
| 2 | 41,963.213 | -0.13% | 78.473 | 0 / 0 / 307 |
| 8 | 97,786.552 | -0.62% | 160.684 | 0 / 0 / 307 |

The maps use the same clock targets, library selection, RAM budget and
synthesis settings as the extraction candidate above. Both passed mapped
CDC timing constraints and the restored RAM boundary audit. These figures
exclude SRAM macro area, power and intrinsic timing. Routed timing and
workload power require physical implementation and activity data.

### Registered cell packages, 2026-12-09

The [native lock](../../rtl/Veryl.lock) pins the public releases
[my_common_cell 0.4.0](https://registry.veryl-lang.org/github.com/shady831213/my-veryl-cells/my_common_cell/0.4.0/)
and [my_generic_tech_cell 0.2.0](https://registry.veryl-lang.org/github.com/shady831213/my-veryl-cells/my_generic_tech_cell/0.2.0/).
Use their published names in the manifest and in Veryl source. With an alias
for the common package, the pinned compiler fails to resolve the default
ordering module on `KeyedSlotPool`. A clean resolution of the December 8
PDMA manifest still produces its original lock.

For 2, 3 and 8 channels, the 56 generated SystemVerilog sources per profile
match the December 8 token streams after accounting for the two package names.
All seven packaged constraint and checker files match byte for byte. The
2- and 8-channel CDC/RDC reviews use fresh elaborations and the same endpoint
criteria. Each profile passed all 51 native tests on both CC and Cranelift,
135 UVM scenarios at seed 19, all nine expected checker rejections and
the 157-cycle SG span check. The odd-depth 3-channel profile passed the
three directed scenarios at seed 41. Physical estimates above refer to
the December 8 synthesis runs.

### Formatting and regression upkeep

The pinned Veryl formatter reports differences in 23 design and 28 native
test files. Handle mechanical formatting in a separate change so behavioral
diffs remain readable. Compare emitted HDL and refresh affected source-bound
review identities when adopting it. The DUT regression runner currently
expands a test list across a single seed list. The delivery profiles use
different seeds per test. If this matrix becomes a regular gate, have the
existing runner consume the measured test/seed pairs and keep simulation
arguments and checker controls there.
See the [regression runner](../../verification/dma/flow/regression.sh) and
[acceptance matrix](../../verification/dma/plans/dual-atomic.tsv).

## Initial ownership review, 2026-11-12

Initial review: 2026-11-12; ownership update: 2026-11-16. Baseline: `6a2bc763`, the qualified burst-window checkpoint.
This review changes ownership and tooling, not DMA architecture or capabilities.
Synthesizable module/package names, instance hierarchy and Veryl hardware source
bodies remain unchanged. Register, execution and memory tests follow their
corresponding owners.

## Responsibilities

| Owner | Contents |
| --- | --- |
| `rtl/src/dma` | Top-level assembly and generated common layout |
| `rtl/src/dma/{registers,execution,memory}` | Register interface/storage, command/window lifetime, bus endpoints respectively |
| `common_cell` dependency from my-veryl-cells | Reusable hardware, component-owned constraint queries and passive custody checker definitions |
| `tech_cell_generic` dependency from my-veryl-cells | Generic RAM providers; no technology deployment |
| [`verification/dma_vip`](../../verification/README.md) | AXI integration, channel drivers, IRQ handling, task lifetime and result checking shared with the managed subsystem |
| `verification/dma/env` | Standalone platform assembly, device-level software, reset and coverage collection |
| `verification/dma/tests` | Independently selectable DUT/TB scenarios and standalone oracles |
| `verification/dma/tb` | DUT/VIP wiring, explicit binds and generated software-facing packages |
| `impl/dma` | Integration profiles, explicit full-design reviews and design qualification |
| `tools/rtl-flow/implementation` | Generic tool adapters, validation, immutable run inputs and report gates |

Source directories express ownership without introducing extra RTL wrappers.
Native dependencies now own common-cell hardware/tests and declared resources.
The local copies and compiler patches were removed after byte comparison against
the pinned packages. See [tool ownership](../../tools/rtl-flow/README.md).

## Findings and fixes

1. **Flat DMA source and test trees.** Register, execution and memory owners now
   have cohesive directories. Existing instance paths remain stable; no compatibility
   source trees, include redirects or symlinks were added.
2. **Implementation flows reached into a particular checkout.** Native Veryl
   metadata resolves package resources into the snapshot. Adapters use that copy,
   with separate provider namespaces and explicit instance bindings. They no longer
   guess common-cell paths, private RAM names or synchronizer structures.
3. **Mixed design and tool ownership.** `impl/dma` selects the DMA profile; shared
   Genus/VC logic lives under tools. The old DC implementation path was removed.
   Earlier DC results remain history, not current qualification.
4. **Mixed verification source roles.** Environment and scenario packages are
   separate. The standalone layouts live under `tb/generated` and both benches use
   the register model in `dma_vip/registers/generated`. Checker definitions and DUT
   binds have different owners. Software task construction/allocation is separate
   from observed results and passive coverage data. Channels still own rings.
5. **Incomplete process ownership.** Compile, simulation, schema, coverage and
   implementation entries use owned process-group execution/cleanup. Cancellation
   tests include descendants that ignore TERM. Native error diagnostics invalidate
   success markers, including in standalone schema runs.
6. **Obsolete single-outstanding smoke assumption.** The original smoke failed
   with `expected=3 actual=4` writes after reset. Both accepted payload bursts may
   finish under the existing drain contract. The test was retained and corrected:
   generated Copy/Fence records, Fence-based success, retained W-before-AW work,
   busy before B, no successor Fence, no post-reset traffic and a fresh task after
   reset. It does not infer completion from a write counter or require maximum-sized
   bursts. The task-level VIP oracle and protocol assertions remain intact.
7. **Stale documentation and paths.** RAM use, source ownership, generator outputs,
   launch commands and local links now match the implementation. Empty obsolete
   implementation directories were removed; raw evidence stays private.
8. **Application names in reusable resources.** The passive checkers now use
   `common_cell_mailbox_checker` and `common_cell_async_queue_checker`; DMA selects
   their bindings in its testbench. Library documentation describes cell contracts,
   while DMA usage, software reset policy and workspace compiler commands stay with
   the consumer. Generic constraint examples no longer assume DMA instance names.
   Upstream and development provenance remain recorded. No DMA descriptor, ring,
   channel policy or integration waiver is part of the common-cell implementation.

## Package constraints and review validity

The [package contract](../../tools/rtl-flow/ip/README.md) uses existing Veryl
metadata; it adds neither a dependency resolver nor another TOML parser. The entry
defines provider functions only. Loading a dependency does not create clocks,
apply timing exceptions or inherit waivers. Platform clocks/IO/technology remain
integration-owned. Resource files and their identities travel with snapshots.

The complete old review identity was deliberately rejected. New native exports
contain exactly the same 40 CDC and 1363 RDC records, including all compared field
values. Only after that comparison was the existing review rebound to the current
RTL/resource/configuration/tool identities. No finding or rule was removed.
Ordinary exact-path matching and the restricted unconnected-sink group checks
remain in force; wrong paths, missing findings and invalid groups still fail.

## Evidence and limits

Hardware comparison found 39 unchanged generated SV files after source-map
normalization. The remaining file only reordered the independent `RoundRobin<2>`
and `RoundRobin<8>` packages; each named package body is byte-identical. Generated
RTL was not edited. Fresh native tests, system simulations and implementation
checks qualify the current organization rather than relying on that comparison
alone.

The detailed final qualification is recorded in
[verification results](../../verification/dma/results.md). The standalone smoke
has a failing-before/passing-after record. Package tests cover relocation without
the original checkout, version namespace isolation, missing/escaping resources,
duplicates and immutable outputs. Actual mapped integration checks retain the
adjacent-instance, wrong-depth, impossible-budget and false-path negatives.

This remains the one-channel Linear Copy/Fence RTL profile. There is no new CPU,
firmware, peripheral, multichannel or atomic RTL. Mapping and reviewed structural
checks do not establish routed timing, hold/reset recovery/removal, analog MTBF
or workload power signoff.

## Containment and shared dependencies, 2026-11-16

The [DMA tree](../../rtl/src/dma/README.md) now follows actual module ownership:
register bank → channel → rings, shared engine → Copy window, and memory endpoint
→ independent read/write lanes. Every moved Veryl file retains its bytes and its
module/instance names. Paths express containment without introducing RTL wrappers.

my-veryl owns the compiler installer, patches and reproducer tests; the selected
recipe preserves all three previously qualified fixes. my-veryl-cells owns common
cells, generic RAM providers, their constraints and passive checkers. PDMA retains
its generic flows, integration profiles and explicitly source-bound reviews. A
native lockfile pins package versions/revisions, and the compiler is a Git submodule.
Snapshots continue resolving resources through metadata, not workspace-relative
library paths. Public flow code contains no private deployment settings.

Qualification for the shared-dependency migration: all 26 cell RTL/resource files
and all moved PDMA Veryl files are byte-identical to the checkpoint inputs. Of 42
emitted SV files, 40 match after source-map comment removal; the other two contain
the same specialized package token sequences in a different declaration order.
All five bundled constraint/checker files match. CC and Cranelift each pass all 21
DMA native tests and five shared compiler regressions; nine launcher/installer
checks and 16 generic flow checks pass. Fresh CDC/RDC accepts the same exact
findings for 2 channels (66/2163) and 8 channels (210/4171), with zero unresolved.
The obsolete source identities fail the stale-review gate before refreshed
identities are accepted; no finding selector or timing budget changed.

Fresh 2/8-channel UVM builds each pass all 31 DUT scenarios at seed 19 and
reject all eight checker mutations. Both builds consume the new snapshot,
including the package-owned passive checker. The channel count comes from the
same compile-time setting for DUT, RAL, drivers, IRQ handlers and checkers.

The prior multichannel PPA results remain baseline evidence for the unchanged
hardware. This migration does not claim a fresh synthesis, physical SRAM timing,
routed timing, reset recovery/removal, workload power or MTBF signoff.
