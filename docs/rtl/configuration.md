# DMA elaboration configuration

Both integration tops connect their register frontends to `DmaCore`, which contains `DmaControl`, `DmaDatapath`, the memory clock crossing and the AXI endpoint. Within the datapath, each channel owns descriptor reservations and the shared engine selects a ready head.
An alternative engine implements the same channel-resource and memory protocols;
it does not have to reproduce the register bridge, notifications or CDC queues.
Channel registers remain owned by the channel register modules. Engine-private
accepted commands and retained payloads are not shadow copies of those registers.

## Register ports

The profile input `register_ports` selects the pin list at elaboration. Its
default of 1 selects `DirectDma` with `cfg` and `reg_clk`. A value of 2 selects
`ManagedDma` with `work_cfg` on `work_clk` and `admin_cfg` on `admin_clk`.
Both use the configured 32- or 64-bit AXI4-Lite width. AXI4 and AXI5 memory
profiles support either register topology.

Each physical port has its own frontend, duplex mailbox to the core clock and
response slot. The direct port forwards the accepted request to disjoint owners
and returns the matched result. In the managed topology each channel has independent read
decodes of the same storage and one shared software write port. Work can
always use it. The core-clock input `admin_work_write_enable` allows Admin
to use it concurrently with Work writes to other channels. Work has priority
on a same-channel write collision; the rejected Admin write returns SLVERR.
The integration drives the pin from the effective firmware-only write-enable
register. Tie it low to permanently disable privileged work writes. Each frontend reads hardware discovery locally
in its core-domain target. Responses and backpressure are independent. All
mutable registers have one owner in the core clock domain.

Cold reset is coordinated across the configured domains, with synchronous
release in each domain. The software reset register acts on DMA resources;
pending AXI-Lite responses retain their originating port. For address scope
and same-edge priority, see the [register access contract](../../model/modeling/docs/function-isolation.md#dma-register-access-contract).

## Engine integration contract

`DmaChannels` is a typed wiring interface, not another register bank. The control
plane supplies current ring/configuration values, one-cycle software actions,
event capacity/geometry and the global stop/reset signals. The engine supplies
channel status, command/event pointer advances, reset completion and its retained
internal-fatal state. Its channel count must match the control plane and interface.

An alternative engine preserves these obligations:

- `command_advance` accepts a descriptor; it does not report command completion.
  `event_advance` publishes a fully written error record. Invalid/full event
  storage follows the error contract, rather than silently stalling admission.
- Reset first stops new work for its scope. `clear` acknowledges that the owner
  has discharged every accepted transaction and retained responsibility for that
  channel. The control plane collects those acknowledgements for global reset;
  it does not inspect private engine state or manufacture a drain completion.
- `DmaMemoryPort` accepts a complete bounded request on `valid && ready` and
  returns one terminal receipt on `returned && accepted`. Identity survives CDC
  and external transaction completion. Acceptance creates the drain obligation,
  even when the AXI address has not yet left the queue.
- Slot zero belongs to descriptor reads. The engine uses slots 1..SLOTS for retained Copy/Fill rows and SLOTS+1 for scalar accesses, SG metadata reads and event writes. At its boundary the engine receives one head and a valid indication per channel, plus a per-channel fetch-outstanding indication for reset. A terminal receipt retains its original tag.
- A scoped maintenance request captures producer positions and tracks accepted
  references through execution, suspension and retirement. The engine drives
  one configuration interlock per affected channel, its result, and the failed
  channel bitmap. The control plane enforces the interlock at MMIO commit.

The platform supplies a coherent 64-bit `timer_value` synchronous to `core_clk` and a stable `timer_available` capability. Connect both inputs to zero when the platform has no timebase. DMA reset has no effect on platform time.

The maintenance request and result are synchronous to `core_clk`. Transfer one
32-bit selector, an Abort bit (zero selects Drain) and a `CHANNEL_COUNT`-bit
scope on a `maint_valid && maint_ready` edge. The requester keeps the payload
stable until acceptance. The three-bit status encodes Idle=0, Busy=1, Success=2,
RingBound=3 and ChannelStopped=4. Ready is low while Busy. A terminal result and
its bitmap remain visible until the next accepted request. Direct integrations
can tie the request inputs low. The management MMIO and Function-to-channel
mapping belong to the surrounding hardware.

Integration selects one implementation statically in the top-level composition.
It instantiates the shared channel interface and memory interface with the same
Veryl type arguments at each endpoint. No runtime engine selector, extra FIFO or
compatibility wrapper is required. Replacing an engine still requires fresh
functional and implementation qualification; the interface alone does not prove
its lifecycle behavior or timing.

## Replacing a bus endpoint

The configuration port terminates at `my_common_cell::AxiLiteRegisterFrontend`.
A replacement register target (for example, an APB slave) drives the same
`RegisterPort` in the register clock domain. It must hold an offered operation
through backpressure, return one host response per accepted operation, and
preserve byte lanes and access status. The existing mailbox and register owners
then perform the operation and its side effects exactly once.

The memory clock crossing carries DMA requests and receipts. In the bus domain
`DmaAxiMaster` packs the channel and context selector into address
attributes and classifies response USER. The DMA-local read and write endpoints
own AXI handshakes, beat assembly, directional credits and receipt merging.
The core submits one request at a time through `DmaMemoryPort`. The crossing
routes it into one of three FIFOs for fetch addresses, execution read addresses
or writes. A bus endpoint services the fetch port and both directions of
`DmaMemoryLanes`. It can accept an execution read and write together. It must
preserve each tag and return one terminal receipt per accepted request through
the shared return FIFO, including during channel reset.

## Inputs and dependencies

The [native Veryl manifest](../../rtl/Veryl.toml) defines the default integration
using project properties and one AXI top source root. Both protocol variants
export `pdma_rtl_DmaConfigured`. The AXI version selects a physical port list,
so selecting `integration/dma/axi4` removes AWATOP even at the SV module boundary. The
snapshot flow accepts a JSON override for any subset of the inputs below.
An empty object uses the native defaults. None is software writable.

| Input | Meaning | Default |
| --- | --- | --- |
| `channels` | Physical channels, 1..8 | 2 |
| `prefetch_depth` | Descriptor reservations per channel, including queued and partially returned descriptors | 2 |
| `register_bits` | AXI4-Lite data width, 32 or 64 | 32 |
| `memory_axi_version` | 4 selects the AXI4 port; 5 also exposes the six-bit AWATOP output, tied low for ordinary transfers | 5 |
| `atomic32` | 1 enables native 32-bit Atomic and Semaphore. Requires an AXI5 platform that implements those operations. | 0 |
| `atomic64` | 1 enables native 64-bit Atomic and Semaphore independently of Atomic32. Requires AXI5 and at least 16 retained burst bytes for the two CompareExchange operands. | 0 |
| `memory_bits` | Ordinary AXI data width, 32/64/128/256/512 | 64 |
| `burst_beats` | Maximum beats in one retained memory request, 1..256 | 8 |
| `slots` | Burst rows reserved for each channel | 8 |
| `read_outstanding` | AXI read tracking capacity | 8 |
| `write_outstanding` | AXI write tracking capacity | 8 |
| `request_depth` | Depth of each of the three core-to-bus async FIFOs | 8 |
| `receipt_depth` | Bus-to-core async FIFO depth | 8 |

Async FIFO depths are powers of two and at least four, matching the pinned
`my_common_cell` constraint contract. Slots and directional
tracking capacities need not be powers of two. The maximum retained request must
hold at least eight bytes, including on a 32-bit memory port. Burst splitting
still enforces the AXI 4KiB boundary and actual transfer alignment.

An enabled atomic width is an end-to-end integration promise for the address
spaces on which the capability is advertised. With the width disabled, DMA
reports `Unsupported` before issuing a request. The Rust memory backend can
also return an explicit `Unsupported` for an advertised width. The current AXI
response encoding has no corresponding reason: a plain SLVERR or DECERR on
an issued atomic produces `WriteError`. Such a response also covers ordinary
access failures, so the endpoint cannot infer lack of atomic support from it.

The profile resolver derives bus byte counts, retained-burst bytes, RAM width,
RAM row count and slot-tag width. RTL derives pointer/counter widths and uses an
explicit wrap for non-binary slot counts. The retained RAM is one
`channels * slots` by `memory_bits * burst_beats` 1R1W resource; the per-channel
partition does not imply one physical memory or engine per channel. Slot zero
identifies fetch traffic; slot tags cover `0..slots+1`. AXI ID width is derived as `ceil(log2(2*channels))`.

These capacities are independent because they cover different lifetimes:
retained rows survive faults; AXI credits cover accepted external transactions;
CDC queues cover transfers crossing clock domains. Making one larger does not
automatically require the others to match. Smaller capacities may impose real
backpressure. Legality does not promise a throughput or physical timing result;
those require matched configuration-specific qualification.

Capacity choices also have different physical costs. The retained Copy RAM grows
as `channels * slots * memory_bits * burst_beats`, alongside per-row metadata and
selection logic. Request/receipt CDC storage grows with its own depth and retained
burst width. Write tracking retains queued payloads as well as addresses and tags;
read tracking retains metadata, with separate partial bursts for interleaving IDs. Increasing
read credits therefore does not have the same storage cost as increasing write
credits. The control-budget synthesis model excludes only the inventoried Copy
RAM; FIFO storage and endpoint assembly remain synthesized logic.

These knobs can hide platform latency by allowing more work in flight, but cannot
create another bus port or engine. Both read sources share AR tracking capacity. The AXI endpoint preserves same-ID response order and accepts cross-ID interleaving/reordering. Capacity changes need workload-specific throughput and timing
checks; larger values are not unconditionally better.

Register addresses remain 32 bits, memory addresses 64 bits, and selectors 32
bits. The external address sideband retains the contract's selector plus channel
identity. The memory endpoint checks 35-bit AWUSER and ARUSER, 2-bit
BUSER and RUSER, and 64-bit addresses. The register frontend binds its port
to the AXI-Lite address width and the DMA bridge requires 32-bit addresses.
These checks also apply to direct instantiation outside the profile flow.
The asynchronous queue controller checks each depth against its Gray
pointer requirements before accepting traffic. Descriptor and
register layout, error/fault behavior and software reset obligations are unchanged.
Linear and SG Copy use the same memory port and retained Copy rows. SG list
reads use the descriptor's metadata selector and assemble a 16-byte entry in
4-byte accesses on a 32-bit port or 8-byte accesses on wider ports.

## One resolved profile

```sh
bash rtl/flow/snapshot.sh "$PDMA_RUN_ROOT/snapshot" profile.json
bash verification/dma/flow/compile.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/build"
bash impl/dma/flow/genus.sh "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/synthesis"
```

For a custom profile the snapshot launcher creates a Veryl manifest that references
the same RTL sources and uses the checked-in lockfile. The checked-in `DmaConfigured` module selects native
Veryl type arguments and instantiates either `DirectDma` or `ManagedDma`. Veryl still owns
source discovery, dependency resolution and emitted file ordering. No emitted RTL
is rewritten, and the design sources are not copied into an alternate tree.

The immutable snapshot retains the resolved configuration alongside its RTL.
The VIP obtains interface names from the compiler's actual output, data widths
and channel counts from this configuration, and independent expected payloads
from its scenario objects. Checkers size their identity tracking from the same
slot count. Implementation derives ports, RAM geometry and FIFO constraints from
the snapshot rather than a second editable set of dimensions. A later conflicting
channel override is rejected. Each different integration profile requires its
own snapshot and qualification results.

## Qualification status

The [shared cell upgrade](../../verification/dma/results.md#shared-cell-upgrade-and-managed-drain-2026-12-30)
records functional and crossing checks for the current pins and the
standalone memory drain wiring. [Mapped setup with managed drain](../../verification/dma/results.md#mapped-setup-with-managed-drain-2026-12-31)
passes six of seven standalone profiles. Managed 8 × 512 remains open.
The [per-channel Work synchronization checkpoint](../../verification/dma/results.md#per-channel-work-synchronization-2026-12-29)
covers the current `WORK_SYNC` readback on every channel in all seven
profiles. The complete DMA functional regression, coverage review and
source-bound CDC/RDC checks passed. The following timing results apply to
their respective historical designs.

The [published cell comparison](../../verification/dma/results.md#published-slot-and-stream-cells-2026-12-23)
records the earlier slot and stream cell migration and its measured configurations.
The [per-channel burst limit checkpoint](../../verification/dma/results.md#per-channel-burst-limits-2026-12-23)
used the local review revision of those cells. All seven
profiles passed functional, coverage and CDC/RDC review. The
[mapped setup results](../../verification/dma/results.md#mapped-setup-with-per-channel-limits)
cover 1 GHz core and memory clocks and 500 MHz register clocks. The two
eight-channel Work/Admin profiles reached +3.9 ps core slack at 64 bits
and +1.3 ps at 512 bits. RAM macro timing and routing remain open.

### Previous typed slot checkpoint

The [typed slot checkpoint](../../verification/dma/results.md#full-regression-checkpoint)
passed the same functional, coverage and CDC/RDC reviews. Six profiles
met mapped setup. Managed 8 × 512 missed core setup by
[4.9 ps](../../verification/dma/results.md#managed-eight-channel-512-bit-setup)
before the burst limit calculation moved ahead of channel selection.

### Previous byte realignment checkpoint

The [byte realignment candidate](../../verification/dma/results.md#byte-realignment-2026-12-16)
passed functional coverage, source-bound CDC/RDC review and mapped setup
checks on seven profiles. Four met setup in the standard flow. The three
eight-channel profiles required [extra optimization](../../impl/dma/README.md#reproducing-an-extra-optimization-pass).
The 8-channel, 512-bit Work/Admin profile reached +0.1 ps on core and
0 ps on the memory bus. See the [per-profile results](../../verification/dma/results.md#mapped-timing-and-area-with-byte-realignment)
for the exact snapshots and RAM timing assumptions. Reproducing this
candidate requires [my-veryl-cells at a340e1f7](https://github.com/shady831213/my-veryl-cells/tree/a340e1f7ad656c45232946d350ce074580e717ff).

The following results apply to earlier revisions.

### Admin write enable

The managed Admin write-enable regression covers both register topologies at
2 and 8 channels with native atomics, the default direct build, and a managed
3-channel AXI4 build with 64-bit registers and 128-bit memory. All six closed
the whole-core coverage gates and source-bound CDC/RDC review. Four met the
standard mapped setup targets. A second logic optimization on each failing
mapped database brought the 8-channel managed core from −2.0 ps to 0.0 ps.
The 3-channel AXI4 memory read return path improved from −40.9 ps to −28.4 ps
and remains open. See the [measurements for each configuration](../../verification/dma/results.md#mapped-timing-for-the-admin-write-enable-change).

### Channel scaling

Functional checks cover every count in 1..8, the default 64-bit memory profile,
a 64-bit register/128-bit memory profile with three channels and three slots, and
a 32-bit memory profile with one channel, one slot and three-beat bursts. The
ten configurations passed 408 positive scenario runs and rejected eight checker
mutations per configuration on the November 19 testbench. The default
2/8-channel throughput comparison retains the
baseline's zero payload bubbles and measured command latency. Fresh source-bound
CDC/RDC gates pass at both counts with zero unresolved findings. See the
[verification record](../../verification/dma/results.md) for exact coverage.

At checkpoint `4de9cb7f`, the default two- and eight-channel profiles and the
narrow one-channel profile met synthesized setup. Both default profiles passed
the restored-database audits. The three-channel profile with 128-bit memory
missed core setup by 43.2ps. At `9500c28c`, all four profiles met setup
and passed the restored-database audits.

At `34f5e795`, the RTL with Write, Fill and Timestamp met the control-budget
setup targets at the default two- and eight-channel profiles. Both passed
all ten clock-crossing timing budgets. The [timing comparison](../../verification/dma/results.md#execution-descriptor-timing)
reports the configuration-specific area, power and slack.

With Wait and scoped context maintenance, both the default two- and eight-channel
profiles meet synthesized setup at 1 GHz core/bus and 500 MHz register. Changing
register admission and Copy address progression closed the eight-channel core's
previous −2.4 ps WNS and 1,109 violating endpoints. All ten mapped crossing
budgets pass in each profile. See the [timing and PPA comparison](../../verification/dma/results.md#register-and-copy-timing).

The native AXI5 profiles enabling both atomic widths also met final synthesized
setup at two and eight channels with the default 64-bit memory bus. See the
[per-clock measurements](../../verification/dma/results.md#mapped-synthesis-with-both-atomic-widths-enabled).

The [eight-channel wide profile](../../rtl/profiles/managed-8ch-512.json)
combines a 512-bit AXI5 memory port, both atomic widths and two 64-bit
register ports. With eight beats per burst and eight slots per channel, its
Copy RAM holds 64 rows of 4,096 bits. The eight-channel 64-bit memory build
isolates channel scaling at the default bus width. The three-channel AXI4
build also checks a non-power-of-two count with a 128-bit data bus.

The [verification record](../../verification/dma/results.md) retains historical
measurements, including a 1,024-bit experiment outside the current range. The
capacitance-only RAM boundary still excludes physical SRAM area, power and
intrinsic timing. New profile legality is not physical signoff.
