# PDMA REBUILD WORKSPACE

## Project direction

PDMA is a programmable copy engine for virtualized systems. Keep the direct
configuration usable without firmware. Managed allocation/lifecycle policy belongs
to firmware, Function/context enforcement to peripheral hardware, and memory
translation/requester identity to the integration platform. Keep standalone DMA usable
independently of the managed subsystem. Do not describe modeled isolation as
complete SR-IOV, FLR, ATS/PRI
or logical-channel oversubscription support, and do not rename existing DMA APIs
merely to match the project tagline.

## Public repository policy

The GitHub repository became public on 2026-11-06 with explicit user authorization.
The public scope includes its existing branches, tags, history and commit identities.
The GitLab repository's visibility was not changed.

PDMA-authored RTL, model, firmware, software, tools, tests and documentation are
licensed under MIT OR Apache-2.0; see the repository-root licenses and README.
Third-party notices and terms remain applicable to their respective material.
The public repository pins an unpatched upstream Veryl compiler through the
my-veryl submodule. The helper owns historical backports. Cite the public
[pcie_modeling repository](https://github.com/shady831213/pcie_modeling)
for their origins. External upgrades do not
automatically change PDMA's toolchain. Any further changes to repository visibility,
history or commit-email disclosure require explicit user authorization.

History was sanitized on 2026-11-06 to replace machine-local reference paths.
Use the rewritten history on `github` and `origin`; do not merge pre-cleanup
archive branches into active branches. Push active changes explicitly to both
remotes. The local default push destination and active branch upstreams remain
GitHub. Do not use `--all` or `--mirror` to publish local archive refs. Author and
committer identities were preserved. Both remotes accepted the sanitized active
branches and checkpoint tag on 2026-11-06.
Force pushes are now disabled on both remotes. Use ordinary fast-forward pushes;
do not force-push or weaken branch protection without new explicit user authorization.
The post-rewrite check found that GitHub still serves old unreferenced commits
through its API. Clean reachable history is not proof of server-side erasure.
The user accepted the residual visibility of old machine-local reference paths
before authorizing publication; do not describe those old objects as erased.

## Current state

The user authorized a clean PDMA restart on 2026-09-09.
The previous implementation, including the last uncommitted memory refactor and
the retired sync model, is preserved on:

- Branch: `backup/pdma-before-rebuild-20260909`
- Commit: `51707fe1d38e261a188e1d0ac14243c0caf58127`

The replacement `contract`, `dma`, and `host` implement minimal statically configured channels.
The old implementations and `model/retired` remain only on the backup branch.
Do not restore their compatibility interfaces without a user request.

## Scope and retained material

The executable model is under `model/modeling`; read its `AGENTS.md` for model work.
RTL preparation is under `rtl`, `verification/dma`, `impl/dma` and `tools/rtl-flow`.
The managed subsystem is a separate composition of the DMA and peripheral hardware.
Keep CPU implementation, boot storage, platform address decoding and interrupt
delivery outside PDMA RTL. See `docs/rtl/subsystem.md` for the boundary.
`rtl/` remains the DMA package. `subsystem/` consumes it as a native dependency.
`ManagedSubsystem` retains four clock domains. PF and Work share Work,
firmware management and Admin share Admin, and the core and memory bus
each have their own clock. Preserve the destination acknowledgement before
successful management write responses, and drain both register domains plus
DMA memory before acknowledging platform quiescence. Keep external consumer
profiles in `verification/subsystem/profiles`, outside the reusable package.
Physical application tops live in `integration/{dma,subsystem}` so a dependency
does not acquire mutually exclusive tops. `firmware/` contains the bare-metal
library and reference board. The Terminus host adapter and system testbench
belong in `verification/subsystem/`. Never require firmware for DirectDma.
`docs/rtl/architecture.md` records confirmed inputs and unresolved design choices;
it does not supersede the system specification under `model/modeling/docs`.
The DMA register-access slice has native tests: a 32/64-bit AXI4-Lite frontend,
reg/core CDC and object-owned registers. Standalone `DirectDma` exposes one direct
AXI4-Lite port. `ManagedDma` exposes separate Work and Admin ports, each
with its own register clock, mailbox to the core and response credit. Both tops
reuse the same DMA hardware and register ABI. The channel grant and Function
window remain outside the DMA core. `DmaCore` implements configurable 1..8 physical channels with one shared
linear/scatter-gather Copy, Write, Fill, Wait, Timestamp, Fence32/64 and Trap engine, statically configurable register/memory data widths,
reserved burst rows per channel, independent read/write outstanding capacities,
core/bus asynchronous queues, a reg/core mailbox and reset drain. Software
can submit Copy followed by Fence and poll its memory marker for completion.
An AXI5 profile can enable native Atomic and Semaphore independently for each
operand width with `atomic32` and `atomic64`. Both default to off. The shared engine issues AtomicStore,
AtomicSwap and AtomicCompare and waits for every required R/B return before
retirement or reset completion.
This covers the nine DMA command families. AXI4 exclusive atomics remain an
optional future endpoint. Qualification applies to the measured configurations.
The 2026-11-18 configuration
checkpoint passes functional checks for every count in 1..8 and representative
32/128-bit memory profiles, with fresh source-bound CDC/RDC gates at 2 and 8.
At checkpoint `4de9cb7f`, control-budget synthesis passes at default 2 and 8
channels and at the narrow 1-channel profile. The 3-channel wide profile misses
core setup by 43.2ps. The November 19 update passes 448 functional runs across
14 configurations, rejects 112 checker mutations and passes fresh CDC/RDC
reviews at 2 and 8 channels. At `9500c28c`, narrow one-channel, default
two- and eight-channel, and 128-bit three-channel synthesis all meet setup.
The earlier 2026-11-16 implementation results retain their original source identity;
see `docs/rtl/multichannel.md` and `verification/dma/results.md`. Aligned long-copy throughput
has its own zero-delay qualification; other profiles remain open. See
`docs/rtl/minimal-copy.md`. Register reset action/clear ports alone remain
integration boundaries, not evidence of transaction drain without that owner.
`DmaCore` statically connects control, execution and transport owners through typed
interfaces without adding storage or cycle cuts. `rtl/Veryl.toml` selects
the development integration profile (32-bit registers, 64-bit memory, eight rows
per channel). RTL, VIP and implementation consume one resolved snapshot profile;
dependent widths and RAM dimensions are derived. See `docs/rtl/configuration.md`
for the supported parameters and configuration-specific qualification status.
Follow `rtl/README.md` for source and verification ownership. PDMA consumes the pinned `external/my-veryl` submodule for compiler recipes,
regressions and installation, and exact `my-veryl-cells` package versions through native
Veryl dependencies and `rtl/Veryl.lock`. The user authorized this shared migration
on 2026-11-16. Keep generic PDMA flows here; do not restore local copies of compiler
patches or reusable cells. Updates remain deliberate, qualified pin changes.
The 2026-11-11 implementation target is 12nm with Genus: core and bus clocks
at 1GHz, register clock at 500MHz, still three asynchronous domains. ULVT is
forbidden; qualify library selection, mapping exclusions and actual mapped-cell
identities. Both CDC and RDC must use VC SpyGlass with PDMA-owned constraints
and reviewed findings. The Genus and VC SpyGlass flows are implemented;
the four control-budget logic estimates at `9500c28c` report 0ps worst setup slack.
SRAM area/power and intrinsic timing remain excluded
and unqualified. The
redundant mailbox startup gates are removed; CDC/RDC reviewed gates accept only
source-bound, path-specific findings, including exact unconnected/no-clock sinks
with disabled consumers. Group counts never substitute for endpoint proof; raw
reports remain available. See `docs/rtl/throughput-review.md` for the current
proof limits and physical timing/MTBF obligations. Historical DC results and
randomized simulation do not substitute for these checks or physical signoff.
Genus and VC share generated clock SDC from the design profile. Instance-scoped
mailbox/FIFO constraints are reusable without creating platform clocks or global cuts;
fresh mapping validates the 0.5ns budgets and local synchronizer paths. See
`docs/rtl/constraints.md`; mapped timing does not close routed timing or MTBF.
Keep deployment, proprietary inputs and raw reports private; generic executable
flows and design constraints belong in the repository.
Veryl metadata v2 resolves package-owned constraint/checker resources into the
immutable RTL snapshot. Generic implementation adapters live under
`tools/rtl-flow/implementation`; `impl/dma` owns profiles and explicitly selected
source-bound reviews. Never load current workspace IP scripts to qualify an old
snapshot, and never apply waivers merely because a package is a dependency.
The 2026-11-13 synthesis flow defaults to `PDMA_MEMORY_MODE=control-budget`:
one `(channels * slots)` x `(memory_bits * burst_beats)` Copy RAM provider is bound to a generated
capacitance-only Liberty leaf. The development flow defaults to 2 channels; 8 is
the final qualification target. Every count in 1..8 is supported. `generic` retains standard-cell array synthesis; FIFO storage remains
synthesized in both modes. Never treat the placeholder's zero area or boundary
delay as a physical SRAM property. Ordinary RTL uses `auto_ungroup=both` and
`boundary_opto=true`, without retiming; RAM leaves and synchronizers retain their
specific protection. Genus resolves package-owned CDC scopes using native RTL
origins after hierarchy optimization, with fresh collections and unchanged path
budgets. See `docs/rtl/memory-budget.md` and `docs/rtl/memory-budget-review.md`.
The model's Cargo workspace contains the core `contract`, `dma` and `host` crates, the
managed MVP's `hw-components` and `firmware`, shared PDMA `software`, system scenarios,
and uses six reusable building blocks from crates.io:

- `hw-model-pipeline`
- `hw-model-swenv` (SoftwareEnv and main/ISR execution)
- `hw-model-io`
- `hw-model-irq`
- `hw-model-schema`
- `hw-model-schema-macros`

The six libraries and their independent consumer fixtures are maintained in
[hw-model-rs](https://github.com/shady831213/hw-model-rs). PDMA consumes registry versions
with checked-in checksums. Keep path dependencies and `[patch.crates-io]` overrides
for these libraries out of the normal build. See `model/modeling/docs/publishing.md`
for release provenance and `model/modeling/docs/schema-export-review.md` for the
historical schema review. Future releases require explicit user authorization.

The original scenarios sources are preserved on the backup branch only.
The new `crates/scenarios` contains current-model integration tests. Current acceptance
uses these system scenarios and the active crates' boundary tests.
The obsolete architecture specification and v0.x plans were removed from
`model/docs`; use Git history for those documents, not as current requirements.
Current architecture and reset documentation live under `model/modeling`.
`model/modeling/docs/firmware-dma-goal.md` records the next major direction,
not implemented behavior or an automatic implementation order.
`model/modeling/docs/firmware-dma-mvp.md` defines the approved architecture-validation
milestone before broader feature work. The implemented split is `dma`, `hw-components`
and `firmware`, with concrete wiring in `scenarios/tests/firmware_managed/harness`.
The standalone managed-runtime crate was removed after user review. Ordinary and
managed transports share the framework's split pending-interrupt capabilities.
DMA consumes IO memory capabilities; built-in error classification retains a concrete
memory error conversion. Its normal dependency tree has no Tokio. The software crate
owns SoftwareEnv, main/ISR execution, progress notifications and tracing. IO owns
memory/register access, supplied byte backing/allocation and public `memory::storage`
policies in one crate, with no schema dependency. Custom IO implementations remain
independent of the supplied backing types.
Hardware owns schema register windows and their effects. IO uses only std; no
separate memory or storage package remains. IRQ primitives are independent.
The managed assembly has independently firmware-managed channel windows, independent boot status,
and separate in-memory control command/response rings with bootstrap and bidirectional
doorbell registers. Host and firmware share `software::ring::SoftRing`; doorbell waits
are independent of DMA interrupt dispatch. Ready leaves DMA closed; Host requests
a channel and releases it through firmware, which serially awaits real DMA reset before
acknowledging reset or release. One PF management client pipelines bounded asynchronous
requests naming target Functions over one control ring pair. VF ports only operate granted
DMA data channels. Firmware owns Function-to-channel
allocation; peripheral registers enforce MMIO ownership and route channel notifications.
See `model/modeling/docs/{control-channel,function-isolation}.md`. Managed DMA can
use independent Function memory capabilities or an explicitly shared backend.
DMA tags accesses with channel/context selectors; hw-components resolves owner
registers and optionally an instance-sized context table. Context attributes are
an extensible schema record, initially Default/PASID (Default differs from PASID zero).
Runtime selects injected Function/address-space backing; allocation stays platform-owned.
PF control memory has its own enable-frozen configuration, not a reserved table slot.
Firmware supports Create/Drain/Abort/DestroyContext through its existing control queues.
Hardware accepts an atomic context-ID plus Drain/Abort request; firmware implements
Destroy by awaiting Drain success and explicitly clearing valid. A retained failed-channel
bitmap is the final context-map bank and covers all detected failures in the operation scope.
DMA captures producer frontiers, discards unstarted or parked Abort targets and retains
accepted task references through suspension until terminal retirement. Running Abort
targets remain command-atomic unless they park. Drain encountering parked work returns
ChannelStopped with the retained failure bitmap. Failure retains the binding
and permits channel-reset recovery. See model/modeling/docs/context-contract.md for
mandatory software lifetime/submission obligations. No PASID/IOMMU translation,
Function reset/FLR or PCIe integration is implemented.
Managed firmware handles DMA fatal notifications, closes work windows and publishes
PF events over an independent in-memory event ring and event doorbell. Event failure
is retained in PF-readable firmware-owned status without retries or backpressure.
ResetDma preserves grants/bindings and management state but leaves work windows closed;
ResetEvents rearms only a failed event producer. See docs/spec.md and docs/fatal-events.md
under model/modeling for system requirements, including firmware and RTL obligations.
PF-only firmware management retains per-Function work MMIO and IRQ isolation.
Hardware checks the platform-selected PF identity on every control-register access;
firmware validates request targets and channel ownership. The agreed future VF FLR
contract requires PF to release all target channels successfully before FLR and
prevent reacquisition until FLR completes. No firmware FLR ingress or repeated
cleanup is needed: application ACK may be immediate under that precondition, while
PCIe drain/controller handshake stays at integration. Direct FLR without preparation
is unsupported, with no automatic check or recovery. PF FLR is a separate scope;
FLR remains unimplemented. See `model/modeling/docs/function-isolation.md`.
The generated header under `model/modeling/include` describes the current contract.
`docs/white_boards/**` remains exploratory background.

The current implementation has an instance-configured channel count with independent reset,
command/error-event rings and one shared DMA execution pipeline. Copy retains independently
selected linear/scatter-gather endpoints. Write, Fill, Wait, Atomic, Semaphore, Fence,
Trap and Timestamp share the same accepted ownership and reset boundaries. Successful commands
produce no event; software observes Fence storage and explicit Trap notifications.
Atomic32/64 capabilities are immutable instance configuration, defaulting off in
ordinary constructors. Atomic has no old-value destination. Ordinary false Wait and
Semaphore Wait release the shared grant without setting fault status; same-channel
successors remain blocked. Stopping errors latch before event I/O; event-full,
event-write and event-configuration failures are fatal, never admission backpressure.
Trap has an independent sticky cause and write-one acknowledgement; the IRQ line reflects all currently enabled, unmasked causes.
Recoverable payload PageFault parks the original command and both Copy
cursors, including successful read scratch for a failed write, while peers can run.
Owner software repairs through its platform, observes FAULT_STATUS.faulted and
writes RESUME.request=1 in channel work MMIO; both registers are 32 bits. No fault
event or DMA IRQ is produced. Software must serialize repair/resume with
resource lifecycle operations. Platform-defined opaque tags distinguish fault
sources even when channels share a Function/PASID; the MMU echoes tags rather than
interpreting PDMA channel IDs. hw-components exposes authorized source/identity
sideband mapping; MemoryIdentity stays address-space-only. Tags must retain their
association through outstanding reports/handlers. Software must coordinate
reset, release and reallocation and retire old fault handling before reuse; hardware
does not correlate late or duplicate requests with fault episodes. Error-only Event
records have no Success or IOC fields. Fence and Timestamp target PageFaults park
like ordinary command writes; permanent failures stop with WriteError. Timestamp
samples an injected external timer once and retains that value through write faults.
The harness owns time progression; neither sampling nor DMA reset advances/resets it.
See `model/modeling/docs/copy-engine.md` and
`model/modeling/docs/page-fault-recovery.md`. No true MMU, PCIe integration,
oversubscription or global barrier semantics are added. Do not expand that scope or
recreate the old API surface to satisfy historical tests.

## Working rules

The 2026-10-21 decision withdrew the first Signal/Wait feature. The approved
2026-10-22 copy-engine command families replace that design while retaining generic
memory atomics and reset during pending context maintenance. Use
`model/modeling/docs/copy-engine.md` for the current command contract and the
copy-engine reassessment in `model/modeling/docs/firmware-dma-goal.md` for future
decisions. HSA is a semantic reference; AQL compatibility is not a current goal.

- Use native Rust module paths. `#[path]` and conditional path redirection are forbidden;
  do not bypass this with `include!`, symlinks, or duplicate source trees.
- Preserve retained building-block behavior and tests.
- Keep PDMA wire/protocol rules in `contract` and shared software algorithms in
  `software`. An `Entry` type parameter alone does not justify framework placement.
  Generic schema/runtime crates expose no PDMA ring protocol or ring types and have
  no normal dependency on PDMA crates; transport, CPU and notification mechanics
  remain in the generic runtime.
- Add failing behavioral tests before new model implementation.
- Keep hardware behavior deterministic and step-based, without cycle timing.
- Hardware never stores or invokes software interrupt handlers.
- Keep explicit CPU-local resource and interrupt-dispatch safety guarantees intact.
- Do not impose CPU affinity on ordinary drivers or rings. CPU-specific resource
  checks and main/ISR scheduling belong to runtime; queue ownership is not CPU identity.
- Keep memory ownership and backend selection outside hardware behavior.
- Keep Rust files below 250 pure LOC and use the workspace lint configuration.
- Do not weaken tests to pass validation. Keep Rust safe except at the embedded
  platform boundary in `firmware/reference/`. Use narrow, locally documented
  unsafe operations for the startup ABI, MMIO and trap registration only.
  Keep firmware policy, model and verification adapters free of unsafe Rust.
  The only verification exception is the Rust 2024 export attribute
  `#[unsafe(no_mangle)]` on integer-only DPI-C functions in
  `verification/subsystem/dpi`. No pointer arguments or unsafe blocks.
- Do not stage build caches or incidental agent state.
- Do not add local-machine details or commercial EDA deployment information to
  tracked files: server identities, installation paths, license settings,
  proprietary technology/library inputs, logs and reports stay outside this
  repository. This restriction concerns commercial EDA tools, not public
  open-source tooling. Authorized Veryl versions, patches, generic launchers and
  public provenance may be maintained here without machine-specific settings.
  Reproducible commercial-tool invocation, verification/regression, synthesis,
  generic constraints and report checks also belong in the repository. Inject
  deployment settings through arguments/environment or a trusted private config;
  see `tools/rtl-flow/flows.md`. Do not move reusable flow code out merely because
  it invokes a commercial tool.
  Check the staged diff against this restriction before each commit.
- Launch long tool jobs in detached tmux sessions; persist invocation, logs and
  exit status under ignored `.omo` or `.run` state so interactive shells and Codex
  do not own their lifetime. Keep short status queries separate from job execution.
- Use `GIT_MASTER=1` before every git command.
- Use short English commit messages matching repository history.

## RTL microarchitecture working principles

Reusable cells, their unit tests, constraints and passive checkers belong in
[my-veryl-cells](https://github.com/shady831213/my-veryl-cells), consumed through
native `my_common_cell` and `my_generic_tech_cell` dependencies. Use those cells instead
of duplicating transport/storage/selection logic. Technology-specific providers
stay behind their public RAM contracts. Keep DMA/PCIe protocols and lifecycle
policies outside shared cells. Generic tool fixes belong in the pinned
[my-veryl](https://github.com/shady831213/my-veryl) helper, not local patch copies.
Do not add machine-local source references to Git.

Adapted from [pcie_modeling](https://github.com/shady831213/pcie_modeling).
These principles apply to the DMA-core scope; they do not import that project's
topology, technology targets, tool deployment or implementation results.

- Keep the functional model semantic. Feed missing ownership, ordering and
  lifecycle contracts back into the specification/model; do not make it mirror
  RTL RAM ports, muxes or exact cycle counts.
- Describe hardware top down: module responsibilities, state lifetimes, register
  cuts, storage access, hazards, timing paths and tradeoffs. Keep experiment
  chronology and evidence separate from the architecture description.
- Make allocation, binding and release physical: selection, handshakes, row write
  enables, identity retention and the terminal event that permits reuse. Define
  simultaneous-event priority and when released capacity becomes visible.
- Array syntax does not prove a memory implementation. Account for storage,
  read/write ports, arbitration, mux depth, fanout and latency. Keep per-entry
  state and update priority cohesive; place allocation and cross-entry decisions
  at their actual shared owner. Do not split storage merely to simplify code.
- Use native interfaces/modports and typed payloads. Flatten only at real
  integration boundaries; adapters must not silently add storage or latency.
- Express internal invariants as executable assertions, not synthesized sticky
  error monitors. Preserve actual protocol, admission and runtime error behavior.
- Verify the real DUT against an independent oracle. Check identity, causal
  order and delivery skew, including no early completion or lost ownership;
  avoid imposing accidental same-cycle behavior or designing around test probes.
- Compare performance under matched source/configuration and constraints. Do not
  move cost outside the measured boundary or weaken throughput requirements to
  claim improvement. Elaboration success is not physical feasibility.
- Iterate with small and representative configurations and explicit scaling
  analysis. Validate maximum configurations at stable milestones; keep required
  final coverage. Run focused regressions first, then affected end-to-end paths.
- Keep compiler crashes distinct from expected runtime failures. Zero selected
  tests, retry-only passes or weakened assertions are not qualification evidence.
- Reuse immutable build artifacts only when all relevant input identities match;
  isolate outputs and distinguish reuse from fresh builds. Measure build/runtime
  costs without reducing verification to improve reported turnaround.
- Replace an unsuitable architecture rather than accumulating wrappers. Reuse
  mature primitives and remove obsolete paths/tests/dependencies; history is the
  archive. Distinguish sourced hardware facts, deductions and hypotheses, and do
  not assume a model's transaction identifiers require a central RTL table.
