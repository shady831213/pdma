# Whole-DMA coverage holes

## How to read a reviewed point

The [review table](coverage/points.tsv) identifies the channel profile, instance,
metric, site and exact missing outcome. A logic site is a line offset from the
generated module declaration. Condition records also identify the expression.
An entry can record successive locations as
`original => native top => AXI beat slices => separate execution queues => byte realignment => typed slots => per-channel burst limits => managed memory drain`.
The same rule applies to expressions, outcomes and the profiles selected
for an exclusion. A new revision can retire an exclusion for one profile
while retaining the historical review for older snapshots.
For example, the split write lane supplies one valid bit where the shared lane
used valid and write together. The disabled-atomic case still requires the
impossible denial of a valid ordinary write by the atomic collector.
The hardware fingerprint selects the applicable revision. When a site stays
in place, the last recorded coordinate continues to apply.

The byte realignment revision moves the common instance from `dma.hardware`
to `dma.core`. A site marked `retired` contributes no exclusion for that
revision. The old size selection and response decoding expressions were
removed from callers. A newly observed hole still needs its own evidence.

The typed-slot revision moves memory width checks into the AXI endpoint
and checks the channel count in the core. Fetch now presents an offer to
the pool independently of available capacity. The failure-frontier check
therefore applies to the offer. A reservation still needs both the offer
and the pool's ready signal. The writer and reader now check credit and
return identity through their respective typed ports.

The per-channel limit calculation moves seven existing sites in the
generated Copy window down three lines. The twelve affected table rows
retain the same expressions, outcomes and reasons. Comparing the raw
missing points before and after the move gives the same set for each
of the seven profiles, excluding diagnostic internal toggles.

The [slot table](coverage/slot-points.tsv) identifies the additional
constant-configuration checks, the disabled Fetch bypass and the keyed
trackers' unreachable clear and unmatched retirement cases. Each AXI
tracker keeps its tags live through a channel reset. Neither instance
connects the optional synchronous clear input. Both qualify retirement
with a lookup hit. The old writer issue-credit exception is retired.
The [burst-row review](fsm-holes.md#burst-rows) covers the additional
extracted transition and the proof that checks it.

The retained-row proofs select each channel's actual counter registers
under `copy.pending[c].transfers`. All previous checks remain required.
For the ordered pool the admission proof retains both
`fetch.slots.cursors.head_index` and `fetch.slots.reserved.level`.
The count qualifies the reserved head and the completion bitmap qualifies
the payload. Cutting the count would let a solver change availability
independently of a reservation or release. Older snapshots use `fetch.reader` and
the completion bitmap directly.
For depths with unused index encodings, the proof checks the fetch head and
both shared Copy cursors at reset and across each transition. The fetch
depth comes from the completion bits. The Copy row count comes from the
snapshot configuration. Checking every partition rules out an out-of-range
row in one channel aliasing a neighboring channel's retained data.
The proof also checks upstream offers during global stop.
For the physical register-port configurations, the checker relocates unchanged
datapath, memory and bus cells to their elaborated instance paths. The
[register port table](coverage/register-port-points.tsv) identifies the
changed register owners and physical-port-specific exclusions. An Admin
read-data bit requires evidence from its own readable registers.
An unqualified channel count in the review table applies to every reviewed
topology at that count. Topology-qualified entries apply only to the named
builds. The [Admin write-enable table](coverage/admin-work-points.tsv) applies
to the later register owners. Admin can read every bit of a ring base through
this interface. The role test checks both all-ones and zero readback. The
single-port build statically selects Work for each channel. Where URG repeats
the same generated branch outcome at one source line, a `#2` or higher suffix
identifies its occurrence in the native report. Each occurrence is counted.
For example, the eight-channel split build observes channel 5's
Fetch failure coincident with producer publication in the frontdoor test at
seed 41. That build requires a native hit for this condition.

The same table records the stop handshake at the standalone integration
boundary. The Direct wrapper uses the default low `memory_stop` input on
`DmaCore`. The standalone split top uses the same default on `ManagedDma`.
In both cases `memory_drained`
starts clear and cannot rise. The ten unreachable control outcomes apply to
the seven reviewed standalone builds. Only the split builds also expose the
four constant port transitions. The complete subsystem drives the handshake.
Its [drain test](../subsystem/tests/reset/quiesce_drain_test.svh) holds a
write response, checks that acknowledgement stays low until the write
completes and verifies recovery after reset. The standalone dispositions
do not apply to that top.

Port records identify a bit and a direction. Channel and burst-row placeholders
expand against the elaborated dimensions. Each expanded row must match exactly
one unhit native point. The [reasons](coverage/reasons.json) cite the source
or test and identify any required assertion witnesses.

The `direct-basic-2` and `split-wide-3` profiles have both native atomic widths
disabled. An Atomic or Semaphore descriptor still exercises the decode,
Unsupported event, and operand-preservation checks. It cannot reach the
semaphore update or issue an atomic AXI request. The endpoint elaborates
without the old-value collector, ties its join signals low, and supplies
Ordinary to the writer. The [atomic-disabled table](coverage/atomic-disabled-points.tsv)
identifies the corresponding expression outcomes, branch choices and pin
directions. The five dual-atomic profiles exercise native operations and
require independent return checks. Each profile is bound to its elaborated HDL.

### AXI read width and response ownership

The hardware fingerprint selects the original reader or the reader with a
beat lookup slice. The latter bypasses the slice at 32 and 64 bits. On wider
ports the slice stores only accepted ordinary R beats. An idle RID cannot
exercise the unowned-response branch, and idle RLAST cannot mismatch an
active burst's length. The `forward-reader` rows cover only illegal responder
behavior. The [wide error test](../../rtl/src/tests/memory/wide_read_errors.veryl)
checks the error attribution for an unsolicited RID and an early RLAST. The
[endpoint errors test](../../rtl/src/tests/memory/errors.veryl) also checks a
late RLAST spanning the beat counter's range.

Backpressure on an ordinary return is legal. The registered reader must hold
a stalled beat, keep ownership after tracker reuse and let atomic returns
bypass the stall. The [wide reader test](../../rtl/src/tests/memory/read_profile.veryl)
checks all three. The original reader's terminal-ready exclusion is inapplicable
to this storage boundary.

At 512 bits, the [wide write test](../../rtl/src/tests/memory/wide_write.veryl)
stalls the final beat after AW has advanced to a second ID. It checks that the
lane data and strobes stay valid, that neither ID gets early B credit, and that
the next full-width beat follows without a bubble. The two responses return
in reverse order and must match their original tags.

For dual-atomic builds, `memory<bits>-<channels>` selects width-specific
points independently of the register topology. At equal channel count the
64-bit and 512-bit memory ports have different constant SIZE bits and take
different AtomicCompare width branches. The review checks the expression
and its occurrence, including repeated LEN tests.

### Write transfer size on a 64-bit port

An ordinary payload write uses the bus width. A partial first or last beat
changes WSTRB. Event writes also use eight bytes. Word operations use four
or eight bytes, and an AtomicCompare pair is capped at the bus width. Thus
every valid address has AWSIZE 010 or 011. Bit 1 cannot toggle. The
`write_transfer_width` assertion checks every AW offer, including offers
under backpressure. The review requires a nonvacuous assertion result before
accepting either missing direction. The rule applies only to the exact
64-bit realignment profiles. ARSIZE still covers narrow reads.

### Scalar write admission

The unsupported-command cases do not exercise every ordering on an ordinary
scalar write. A [directed engine test](../../rtl/src/tests/execution/word_admission.veryl)
holds a Fence before memory accepts it, disables its channel, and gives the
engine credit. It checks that no write issues on three disabled clock edges.
On reenabling, the same address and data must issue once and retire on the
matching receipt.

### Whole-core checks

The [review command](coverage/report/review_dma.py) reports raw hits, reviewed waivers
and outstanding points separately. It binds the review to the RTL snapshot,
DUT wrapper, completed merge and native database fingerprint. A changed design,
a previously waived point that now hits, or a missing witness requires review.
The tool also checks functional bins at both group and instance scope. Four
internal hold-while-stalled checks per register port, plus one on the core
receipt path, have no nonvacuous hits under nominal synchronizer latency.
Each has a corresponding nonvacuous assertion on the same physical path.
Both the hold checks and their witnesses remain enabled.

### AXI4-Lite response credit

The frontend releases an AW/W or AR input slot on internal dispatch. Its
direction stays busy until the corresponding external B or R handshake. The
input slices cannot refill that direction while it is busy. Receiving the
internal response transfers ownership from the active request to its reserved
response slot. For example, a held B can overlap an active read. An active
write with its own B slot already occupied would require two simultaneous
owners of the write credit.

For both qualified register frontends, a reset and single-step induction
checked the active direction, request-valid bit, busy bits, both response-valid
bits and the three input slice occupancy registers. All ten groups trace to
the register clock. Other sequential outputs were unconstrained. The
inductive conditions equate each busy bit to an active request or a held
response of its direction, exclude simultaneous ownership and require empty
input slices for a busy direction. Both opposite-direction overlaps were
satisfiable. The [frontdoor contention test](tests/dut/registers/register_strobes.svh)
checks the returned values as well as progress.

Run the [frontend induction](coverage/register_frontend.py) with the snapshot
and a new output directory to reproduce the two proofs and two overlap witnesses.

### Register mailbox round trip

The frontend consumes the previous response before dispatching another
request. The response acknowledgment and the next request toggle both cross
from the register clock to the core clock. The bank can publish its next
response only after the request reaches it. The relevant question is whether
that publication can precede the return of the response mailbox credit.

The [credit proof](coverage/register_credit.py) extracts the logic driving
the bank's response VALID and the mailbox source READY from the emitted RTL.
In both profiles that cone retained 28 asynchronously reset register groups.
Starting from the actual reset values, the two clocks can tick independently
and either domain can release its reset first on a local edge. Unbounded
reachability found no state with VALID high and READY low. A separate query
reached a second accepted response after the source toggle had changed,
exercising credit reuse. This covers the two sender conditions and the two
bank conditions on the other end of the same connection. It is a statement
about the nominal digital synchronizers. Physical CDC checks remain separate.

To reproduce, use a Python environment with Pyosys including the slang
frontend and ABC. The command verifies the input manifest and writes both
solver transcripts and a snapshot-bound result to a new directory.

```sh
python3 verification/dma/coverage/register_credit.py "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/register-credit"
```

### Ring cursor credit

A command FIFO reservation requires a position below the published frontier.
Software can add entries up to capacity. It cannot move the producer backwards
or change an enabled ring's geometry. The engine advances the consumer once
when it takes a complete head. Event publication has one hardware writer. A
stopping error prevents a second admission and the final successful event write
consumes the reserved space. Software can only free additional event entries.
Channel shutdown and global stop gate both advances before the register bank
can clear or block the ring. Consequently neither advance can arrive without
credit in these integrations. At the component port, a test holds both advance
inputs high across a blocked bank, an empty command ring and a full event ring,
and checks that the cursors stop at their exact limits.
[Ring test](../../rtl/src/tests/registers/ring_registers.veryl),
[Fetch](../../rtl/src/dma/datapath/fetch.veryl), [engine](../../rtl/src/dma/datapath/execution/engine.veryl)

### Admission and outstanding list reads

An idle channel with the execution grant has a complete Fetch head. Admission
registers the winner before decode. Consuming the head either changes the
execution phase or releases the grant. A channel in WalkSegments owns the
grant unless it is closing or device fatal is latched. In particular, an
outstanding list read on a running channel implies the walker is in Receive
and still has that channel's grant. A different owner's late list response can
retire bus debt during reset, but cannot write the selected walker's scratch.

The [admission proof](coverage/admission.py) retains the grant, contexts,
Fetch heads and read indices, independent walker states and list debts, channel
closing bits, device fatal, and global reset's pending bitmap. The bitmap
matters when one channel has acknowledged global reset while another is still
draining. Every channel awaiting acknowledgement must be closing. Once
acknowledged, it remains idle without a grant or list debt until global reset
finishes. These properties make the induction hold for arbitrary unretained
state and arbitrary inputs. The check also requires a satisfiable locked-idle
case. The [late-response scenarios](tests/dut/copy/sg_reset_receipt.svh) exercise
the ownership boundary through the AXI pins and software-visible recovery.

The `payload-global-stop` condition records evaluations of the execution
mux. When reset arrives, the stop input can change before the Copy window
withdraws its offer. In the three-channel build with separate queues,
`pdma_global_reset_mmio_test` hit that evaluation at seeds 19 and 41.
An instrumented replay at each seed saw the intermediate combination
between edges. At the reset edge both the payload and execution request
were invalid. No core edge sampled a stopped payload offer or acceptance.

The `stop-excludes-offer` query checks the actual Copy window output,
before the execution mux can suppress it. It uses only the proven grant
range, closing and cleared-channel invariants. Fatal, protocol failure and
the first reset cycle directly cancel the window. While a global reset
drains, a pending channel is closing and a cleared one cannot own the grant.
Two positive queries require a possible payload offer and a possible busy
global reset separately. These checks guard the sampled behavior even when
the simulator records a transient hit.
The `shared-queue-wide-3` review applies only to the earlier three-channel
builds. All four current managed configurations must hit the native point.
The [stream reset test](tests/dut/channel/reset.svh) holds write responses
and moves the reset through a sequence of in-flight bursts. It checks that
reset stays busy until the held debt drains and that the next Copy reaches
its Fence. Only the three direct builds retain the exclusion for this
revision. Each requires its own proof.

Two additional properties distinguish a span ending from a channel being
cancelled. On a live linear Copy the walker's selected span is always its
last. On an SG Copy an intermediate span can finish and return ownership to
the walker. The induction uses the actual retained descriptors and both
cursors, and checks its packed-field interpretation against the RTL
`span_last` signal for each possible owner. For the second property it
retains the burst-row states and debt. A parked or resumed channel that has
yielded its grant still owns a nonfree row. An uncancelled `done` therefore
belongs to the channel holding the Copy grant. Positive solver queries admit
a linear Copy, an intermediate SG span and an uncancelled completed SG span.
The integration tests also drive reset across a real span write response.

To repeat the induction, supply an immutable snapshot and a new output
directory to the script. It uses Pyosys with the slang frontend and Z3, and
rejects timeouts as well as counterexamples.

```sh
python3 verification/dma/coverage/admission.py "$PDMA_RUN_ROOT/snapshot" "$PDMA_RUN_ROOT/admission"
```

Independent solver queries can run concurrently with `--jobs N`.

### Loss of credit or ownership before a write

- The [word admission test](../../rtl/src/tests/execution/word_admission.veryl)
  puts a device fault between grant and decode. The command consumer must stay
  still. It also holds a Fence write for four clocks and then applies reset,
  fatal or a fresh credit. Only the credit case may issue the tagged write.
- The [buffer cancellation test](../../rtl/src/tests/execution/window_cancel.veryl)
  withholds write credit when a payload read returns. Reset can then cancel the
  row while the RAM read is in flight or while the prepared write is offered.
  The same row is reused for different data and only the new command retires.
- The [burst-window test](../../rtl/src/tests/execution/copy_window.veryl)
  returns two good reads and one malformed read. Restoring write credit with
  the malformed input removed must still issue zero writes. The integration
  raises device fatal on a malformed response, so the component test isolates
  the window's sticky protocol-error gate.

### Inactive Copy rows

In the two- and eight-channel elaborations, an inactive window owner has only Free rows
and zero debt. Its cache, when loading or prepared, names a Write row in the
selected owner. These facts explain why an inactive owner cannot retire or
issue, and why the write mask cannot be empty while a cache entry is valid.

The reset and induction checks used the flip-flops from the generated RTL
for active bits, debt, row states, cache flags, cache owner and slot, engine
owner and the command descriptor. All retained groups use the core clock.
The proof includes the owner's range, mutual exclusion of loading and prepared,
and exclusion of Fill while the cache is live. Without the owner
range, an unconstrained predecessor could select channel 4 on the two-channel
build and alias its RAM row while bypassing channel 0's clear.
The arbiter transition preserves that range. In the eight-channel elaboration,
all eight owner encodings select a channel. We checked the successor cache
condition for every owner/slot pair. For each channel, Done excludes sending a
new request for that owner. Using this lemma, the proof checks each of its
eight rows separately for both prior values of active. A separate query per
channel checks that an inactive owner is drained. A live cache with a writable row and a
retiring owner each had a satisfiable witness in both elaborations. The
[ownership proof](coverage/window_ownership.py) takes the snapshot, a new
output directory and an optional solver job count. Its result lists the
individual owner/slot checks and binds them to the hardware content and proof program.
[Copy window](../../rtl/src/dma/datapath/execution/copy/window.veryl),
[engine](../../rtl/src/dma/datapath/execution/engine.veryl)

### Copy cache ownership

The engine changes `owner` only when the previous grant is unlocked. On that
edge the window sees `selected_valid=0` and clears both `prepared` and
`loading`. Starting a RAM read sets `loading` and records the selected owner
on the same edge. Conversion from loading to prepared retains that owner.
This gives the invariant `(prepared || loading) -> cache_owner == selected`.
The standalone window still checks for a stale owner at its input.
[Engine grant](../../rtl/src/dma/datapath/execution/engine.veryl),
[window cache](../../rtl/src/dma/datapath/execution/copy/window.veryl)

For both channel counts, an independent check retained the four flip-flop
groups for `prepared`, `loading`, `cache_owner` and engine `owner` from the
emitted RTL. All four clocks traced to the core clock. Other sequential outputs
were arbitrary inputs to the one-edge transition. Z3 found no violation at
reset and no transition from a state satisfying the invariant to one violating
it. A stale state *without* the invariant, a cache load, and an owner change
were each satisfiable. These checks support the two owner-mismatch outcomes;
they do not establish whether the cache can stall or be cancelled during a load.

### AXI-Lite input slots

The AW, W and AR channels each use a forward ready/valid slice. Each reports
its stored bit as full. An empty slice always has storage available, and the
frontend only offers the slice a fresh address or data beat while it is empty.
The pin can still see VALID held while READY is low. This disposition applies
to the internal slice input and its allocated slot. The
[overlap test](tests/dut/registers/register_strobes.svh) checks acceptance and ordering
at the bus pins. The cell revision is in the [Veryl lockfile](../../rtl/Veryl.lock).

### EXOKAY and malformed atomic returns

The DMA ties ARLOCK and AWLOCK low. Its AXI5 atomic option uses AWATOP. An
EXOKAY response to one of these transactions requires a responder outside the
endpoint contract. The [ordinary endpoint test](../../rtl/src/tests/memory/errors.veryl)
drives EXOKAY on an owned RID and BID. The
[atomic return test](../../rtl/src/tests/memory/atomic_return.veryl) drives it
on R and B independently, including the last R beat of a split old value. Both
check owner identity, protocol error and failure classification. The atomic
test also drives an extra R beat. These component tests provide evidence for
the corresponding precise subsystem exclusions. The nominal VIP keeps its AXI
protocol checks enabled.

### SG Payload hold

The walker enters `Payload` when it offers a span. At the same rising core edge
the engine advances from `WalkSegments` to `Copy`, which deasserts `walk`.
The walker retains its cursors during the payload transfer and across replay.
A nonfinal span completion selects the next side before the engine resumes
walking. A new command initializes the state, and clear has priority over a
normal update. The explicit `Payload: {}` arm makes no assignment.
[Walker](../../rtl/src/dma/datapath/execution/copy/segments.veryl),
[owner](../../rtl/src/dma/datapath/execution/engine.veryl)

For the same SG disable/re-enable scenario and seed 19, the native branch
report hit this empty arm at eight channels and missed it at two. A separate
passive bind counted both changes of the condition and rising core edges with
reset released, `!start && !span_done && walk && phase == Payload`. The
eight-channel run saw three entries and zero sampled edges. The two-channel
run saw zero of each. Both copies completed with the checked data and Fence.
The review covers the two-channel empty arm only. The nonempty `Read` arm with
its downstream stalled has a separate frontdoor test.
[SG stall scenario](tests/dut/copy/scatter_gather.svh)

The baseline is the [live-reset and address-decoding regression](results.md#live-reset-response-ownership-and-address-decoding). The two-channel merge contains 175 positive runs and the eight-channel merge contains 286. Both reached the goals of all seven declared functional coverage groups. The eight-channel analysis below uses URG **instance** counts. A hit on one channel can fill a module-definition bin while leaving its peers untested.

The [event and Fetch regression](results.md#event-publication-and-fetch-coverage) uses the same DMA hardware. It retains the baseline scenarios and stress seeds. The counts under “Which hardware owns the misses?” describe the original baseline so that each disposition can be traced to the report that identified it.

## Which hardware owns the misses?

The groups below partition the eight-channel DUT. Each hierarchy subtree is counted once. Toggle counts are bit transitions, with separate points for each direction.

| Instance subtree | Line | Condition | Branch | Extracted FSM | Internal toggle |
| --- | ---: | ---: | ---: | ---: | ---: |
| Command fetch and execution | 25 | 204 | 23 | 833 | 56,618 |
| Control and register owners | 36 | 289 | 36 | 0 | 44,892 |
| Memory endpoint | 14 | 84 | 15 | 0 | 8,972 |
| Register bus frontend | 2 | 18 | 3 | 0 | 450 |
| Memory transport | 0 | 2 | 0 | 0 | 644 |
| DMA top itself and internal interfaces | 1 | 0 | 1 | 0 | 6,514 |
| **Eight-channel misses** | **78** | **597** | **78** | **833** | **118,090** |
| **Two-channel misses** | **42** | **316** | **45** | **209** | **43,050** |

The [FSM analysis](fsm-holes.md#reset-during-live-traffic) accounts for all 833 misses. Each of the 64 burst rows contributes eleven transitions excluded by the present protocol ordering and two same-cycle reuse transitions witnessed at the component port. The maintenance machine contributes one transition to an admission-only result. The same accounting holds for 16 rows at two channels. These are source and test observations. The reported denominators retain every transition.

## Line and branch attribution

| Owner | Missing line points | Missing branch points | Explanation for this elaboration |
| --- | ---: | ---: | --- |
| Channel ring registers | 32 | 32 | Each of eight channels instantiates two [rings](../../rtl/src/dma/control/registers/channel/ring.veryl). Software writes the command producer and event consumer. Hardware advances the other cursor. Each instance has two statically opposite-direction assignments. |
| Channel fetch | 16 | 16 | The two [overflow actions](../../rtl/src/dma/datapath/fetch.veryl) per channel require a reserved entry whose exclusive end overflows. Enable validates the entire command ring, the configuration locks its geometry, and fetch masks the index by capacity minus one. These checks bound every enabled slot. |
| Shared execution engine | 9 | 5 | Three statements implement a fallback after opcode validation and dispatch. Six implement EventFull at preparation or publication, or EventConfiguration at publication. See the event lifetime discussion below. |
| AXI atomic return | 2 | 2 | This 64-bit memory port does not receive a 64-bit old value in two 32-bit beats. The [collector](../../rtl/src/dma/memory/axi/atomic_return.veryl) reaches 49/49 lines on the separately measured 32-bit memory, Atomic64 profile. |
| Write FIFOs and mailbox edge detectors | 16 | 16 | Both [write FIFO](../../rtl/src/dma/memory/axi/write.veryl) clear inputs are tied low. Each contributes five controller clear statements and one output-data clear. The four edge detectors in the request/response mailbox also have their optional clear tied low. Reset has a separate path. |
| DMA and AXI-Lite configuration checks | 3 | 3 | Three initialization failures require an illegal command depth/ID width combination, mismatched register address widths, or an unsupported AXI-Lite data width. |
| Other branches | 0 | 4 | One each in CopyWindow (return-channel range fallback), CopySegments (implicit case default), the AXI read endpoint (saturated beat count with RLAST still absent), and the AXI-Lite AR slice (occupied read address held across a clock). The last is a candidate for legal read/write contention. |
| **Total** | **78** | **78** | |

### Can an event ring fill before its stopping error is published?

1. Reset clears both cursors. The event producer has one writer. It advances on the final successful write response. A software consumer update can advance by at most the current occupancy. Until the first publication that occupancy is zero, including on a one-entry ring. [Ring registers](../../rtl/src/dma/control/registers/channel/ring.veryl)
2. Every transition into `PrepareEvent` sets the channel's stopped bit. Arbitration excludes stopped channels. The owner can finish publishing this error, but consuming it or toggling enable cannot admit a second command. Reset clears both the stop and the ring. A one-entry ring **can** be full after publication. An architecturally submitted second stopping command cannot encounter that occupancy in the same reset interval. [Engine](../../rtl/src/dma/datapath/execution/engine.veryl)
3. Enabling the channel latches `configured` until reset. Writes changing the event base or capacity are rejected even after disabling the channel. Invalid initial geometry is reachable because enable checks the command ring. Once event preparation accepts valid geometry, each masked slot's exclusive end is bounded by the validated ring end. Software cannot invalidate that geometry between the event fragments. [Channel owner](../../rtl/src/dma/control/registers/channel/channel.veryl), [MMIO checks](tests/dut/channel/ring.svh)
4. A low `event_ready` also covers blocked or cleared registers. Channel reset takes priority over preparation and publication. Global reset closes every owner and prevents regrant until all owners clear. A protocol-error receipt inhibits issue and releases the grant before the registered device fatal blocks the ring. If a write is already outstanding, its receipt still discharges reset debt. Disabling an otherwise healthy channel can stall issue without changing ring capacity. [Global control](../../rtl/src/dma/control/control.veryl), [event priority scenarios](results.md#event-write-ordering-and-recovery)

These arguments cover legal software updates and the implemented bus failure paths. They assume the endpoint returns each accepted burst to its retained owner and row. An internal custody violation has its own device-fatal path. Evidence about legal occupancy alone cannot justify excluding every false-readiness bin under arbitrary internal corruption. Keep the integrated bins in the report.

## Conditions that merit directed stimulus

RingRegisters contributes 169 condition misses, ChannelRegisters 89, CopyEngine 85 and ChannelFetch 56. Together they account for 399 of 597. Even one expression can contain different cases. For example, in the ring readiness expression URG asks for `!blocked` true while `!clear` is false. The [channel owner](../../rtl/src/dma/control/registers/channel/channel.veryl) includes `clear` in `blocked`, making that term combination impossible. In contrast, software can vary several terms in the ring geometry expression independently.

The baseline invalid-event-geometry scenario sets capacity to three. This exercises the power-of-two check. The following independent term failures were missing on **every event-ring instance** in both baseline configurations. In a separate eight-channel simulation, frontdoor MMIO programmed one failure at a time before enable, read back both fields, then submitted a stopping command.

| Configuration | Isolated false term | Effect checked |
| --- | --- | --- |
| Valid event base plus one, ordinary capacity | Base alignment | Channel fatal reason is EventConfiguration |
| Highest aligned event base, ordinary capacity | Exclusive end fits in 64 bits | Same fatal reason, without publishing an event |
| Ordinary event base, power-of-two capacity with only bit 31 set | Capacity high bit is clear | Same fatal reason, without advancing the ring |

For **each** case the checker required that fatal reason, zero event producer, an untouched event-backing sentinel and an unwritten successor Fence. Seeds 19 and 41 each passed 24 cases. URG showed all three formerly missing geometry rows covered on all eight instances. This establishes 24 reachable condition bins. The experiment used a separate testbench executable and its results are reported separately from the baseline.

### Regression follow-up

- The [event geometry scenario](tests/dut/recovery/fatal.svh) now checks five independently programmed configurations on every channel: zero capacity, a non-power-of-two capacity, the capacity high bit, a misaligned base and an overflowing end. The software allocation keeps its real address and size throughout. Each trial checks MMIO readback, the fatal reason, the untouched backing and the absence of an event or successor Fence.
- The [fault scenarios](tests/dut/recovery/fault.svh) repair the injected fault before writing `RESUME.request=0`. The channel must remain parked with the Fence untouched. Writing one must then allow the original task to complete. Repairing first ensures an erroneous resume cannot hide behind another fault.
- The [AXI-Lite contention scenario](tests/dut/registers/register_strobes.svh) gives the host VIP two outstanding transfers. It waits for the write address and write data to handshake independently before issuing the read. It observes the AR handshake and checks that the earlier write response is still pending one register clock later. It then checks both register values and completes a Copy/Fence. The original VIP limit of one prevented this overlap. The baseline eight-channel AR slice covered 4/5 branches. All three focused profiles covered 5/5.

The focused suite ran six scenarios at seeds 19 and 41 on two and eight channels with 32-bit registers and on three channels with 64-bit registers. Each of the three builds has its own coverage database. The earlier whole-regression totals above retain their original source identities.

### A Fetch address transition hidden by a changed allocation

The eight-channel replay initially lost both directions of channel 2 Fetch address bit 4. In the previous geometry test at seed 41, the Fetch issued reads at page offsets `0xf98`, `0xfd8`, `0xff8` and then `0x000` on the next page. Keeping a correctly sized backing allocation during the new geometry test moved the first fetch to offset `0xf80`. The new trace still crossed the page but kept bit 4 low. The loss was confined to this internal Fetch output; the external memory address bus retained its coverage.

The [command geometry scenario](tests/dut/registers/model.svh) allocates each channel's command ring and follows MMIO geometry rejection with a checked Copy/Fence. With eight channels, seed 45 issued channel 2 descriptor reads at page offsets `0xfb8`, `0xff8`, then `0x000`, `0x018` and `0x058` on the next page. Both toggle directions were recorded on the same executable. The full stress range was seeds 1 through 64, including the two seeds already in the regression.

## Disposition for structural holes

| Disposition | Evidence and scope |
| --- | --- |
| Eligible for a configuration-specific waiver | The opposite-direction cursor assignments are constant branches in each ring instance. Both directions run in their respective owners. The unused clear paths are tied low at the FIFO and mailbox integrations. The fixed external attributes and ID encodings below can likewise be reviewed by signal, bit, direction and profile. These facts concern the instantiated hardware; the shared cell retains its other uses. |
| Credit a direct component or configuration test | Credit the split Atomic64 return in the 32-bit memory profile and the two same-cycle burst-row reuse arcs in the [directed window test](../../rtl/src/tests/execution/window_reallocation.veryl). Keep each witness attached to the configuration and interface that can generate it. Invalid elaboration checks belong in negative configuration tests, separately from successful traffic. |
| Verify the invariant at its boundary | For command Fetch, let `i = cursor & (capacity - 1)`. Given accepted geometry, `i + 1 <= capacity`, so the exclusive entry end is at most the exclusive ring end already checked at enable. The [MMIO rejection test](tests/dut/registers/model.svh) exercises invalid geometry. The [bound assertion](tb/dut.sv) checks every reservation for address overflow; a separate cover property witnesses that each channel actually reserved. In the eight-channel focused suite these had **292 real successes, 292 witness matches and zero failures** across all eight channels. This is a simulation check of the invariant, not exhaustive formal proof. |
| Unreachable with the current opcode set | An unknown opcode (e.g. `0xff`) fails [encoding validation](../../rtl/src/dma/datapath/execution/descriptor.veryl) and raises channel fatal `CommandRead`. A correctly encoded Timestamp with no timer raises an `Unsupported` event in the word-operation branch. Both have [frontdoor tests](tests/dut/commands/descriptor.svh). The later [`opcode != COPY` fallback](../../rtl/src/dma/datapath/execution/engine.veryl) follows handlers for the eight other accepted opcodes. Only Copy can reach that comparison today. A future opcode accepted by the validator but omitted from dispatch could reach the fallback. |
| Credit the observation at its actual boundary | The register-owner test checks read-only producer, consumer credits and clear. At the engine port, a full ring produces EventFull and zero capacity produces EventConfiguration, at preparation and again with the offer stalled. Each case checks that releasing bus ready issues no write or publication. These inputs exercise the defensive hardware action separately from MMIO reachability. The model also tests internally preloaded full and corrupt rings. [Ring unit test](../../rtl/src/tests/registers/ring_registers.veryl), [engine test](../../rtl/src/tests/execution/event_publication.veryl), [model test](../../model/modeling/crates/dma/src/stages/tests.rs) |
| Classify the remaining endpoint and walker branches | The SG walker handles all eight encodings of its three-bit phase. The eight-channel profile uses all eight encodings of the three-bit return channel. The ordinary read endpoint can saturate its beat counter if a slave withholds RLAST beyond the issued length. The [endpoint regression](../../rtl/src/tests/memory/errors.veryl) drives excess beats and requires a protocol error attributed to the original owner. |
| Recheck row transitions on an ownership change | The [FSM review](fsm-holes.md#burst-rows) explains the eleven integration-unreachable arcs per row and exercises the two same-edge reuse arcs at the component boundary. The point table binds each disposition to its row and transition. |

The reported code totals retain the standard DMA scope and all raw FSM transitions. These dispositions add no coverage exclusions.

## Assertion witnesses

The integrated reports record zero assertion failures. Five hold-until-accepted checks had no stalled sample on either primary configuration. Two observe the internal register request/response interface, two observe the request/response mailbox outputs, and one observes the response crossing's output. An external AXI stall or an overlapping register transaction need not stall one of these internal interfaces. These five assertions remain enabled and have no non-vacuous stall credit in this regression.

In the original eight-channel baseline the scoped discard assertion fired on
channels 0 and 7. The UVM maintenance scenario parked those two owners to check
the combined failure bitmap. A subsequent scenario exercised Abort on each
physical owner. All eight discard assertions now have nonvacuous hits.
[Maintenance scenarios](tests/dut/context/maintenance.svh), [qualification results](results.md#whole-dma-regression-and-reviewed-holes)

A separate native test parks all eight owners with **the same context
selector** and then sends one-hot Abort requests. At each completion it checks
the complete parked bitmap, absence of retry and event publication, and
acceptance of a fresh Trap on exactly the released channel. Both native simulator
backends passed. In an isolated mutation, selecting channel 2 also discarded
channel 3. The test rejected it at the parked-bitmap check.
[Engine test](../../rtl/src/tests/execution/abort_scope.veryl)

## Toggle interpretation

Every eight-channel external miss can be traced to a port. All memory address bits toggled both ways. The [read](../../rtl/src/dma/memory/axi/read.veryl) and [write](../../rtl/src/dma/memory/axi/write.veryl) endpoints specify the ID, burst and attribute encodings.

| External port group | Missing bit directions | Reason in this configuration |
| --- | ---: | --- |
| Direct atomic opcode | 4 | The supported AWATOP encodings leave bits 3 and 2 clear. |
| Register bus ID | 8 | AWID, BID, ARID and RID each have one constant bit in the measured AXI-Lite connection. |
| Memory cache, protection, lock, QoS and region | 64 | Sixteen constant attribute bits on each of AR and AW. |
| Memory transfer size and burst length | 24 | A 64-bit data bus and a maximum of eight beats leave SIZE[2] and LEN[7:3] unused on both AR and AW. |
| Other memory signals | 8 | AWID[0] designates the execution path, WUSER is zero and ARBURST is fixed to INCR. |
| **Total** | **108** | |

The two-channel report adds eight misses, all from the two unused channel bits at ARUSER[34:33] and AWUSER[34:33]. These differences follow directly from channel count.

Internally, command and control subtrees account for 101,510 of the 118,090 misses. URG lists every channel's entire `DmaChannels.command[i].producer` as missing in both directions. At the driving channel-zero command-ring output it lists only bits 31 through 6 as missing. The [control wiring](../../rtl/src/dma/control/control.veryl) connects these views of the ring state.

A separate eight-channel run of `pdma_aligned_copy_test` at seed 19 compared channel zero's producer at the ring output and the interface on each falling core clock after reset release. All 2,985 samples matched. Both signals traversed `0 → 2 → 4 → 6 → 8 → 0` and all four tasks completed. On that executable and run, URG still reported no transitions on interface producer bits 31 through 0, while ring-output bits 1 through 3 recorded both directions.

### Separating collection from merge

1. Reporting the original aligned-copy simulation database with its own compile-time design database reproduces the difference before any regression merge. The final eight-channel database contains exactly the 286 distinct original simulation identities from its input list. Its recomputed fingerprint agrees with the merge manifest.
2. Recompiling the cursor witness on the unchanged DUT with `-cm_tgl mda`, `structarr`, `fullintf`, or `modportarr` individually reproduced the same six missing directions. Enabling all four together with `assign` also reproduced it. Every run used the same seed and observed the same five changes at both endpoints.
3. A small SystemVerilog reproducer isolates the connection: a module array output drives a packed-structure array field of an interface through a modport. With this direct connection the interface producer stays uncredited. Connecting the output to a local array and continuously assigning the array to the interface gives the expected toggle counts.
4. The same one-connection experiment on the emitted eight-channel DMA, with the baseline coverage flags, confirmed the result. The private variant added a combinational wire at the control-to-channel boundary. The five observed producer changes and all four Copy/Fence results were identical. URG now credited interface bits 1 through 3 in both directions on that same test.

This isolates a collection limitation for this connection pattern on the measured simulator build. For these six bin directions, use the driving-register counts together with the equality witness. Keep the production RTL, toggle options and raw denominators intact. Other interface fields require their own evidence before receiving the same disposition.
