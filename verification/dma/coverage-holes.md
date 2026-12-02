# Whole-DMA coverage holes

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
| Channel ring registers | 32 | 32 | Each of eight channels instantiates two [rings](../../rtl/src/dma/control/registers/bank/channel/ring.veryl). Software writes the command producer and event consumer. Hardware advances the other cursor. Each instance has two statically opposite-direction assignments. |
| Channel fetch | 16 | 16 | The two [overflow actions](../../rtl/src/dma/channel/fetch.veryl) per channel require a reserved entry whose exclusive end overflows. Enable validates the entire command ring, the configuration locks its geometry, and fetch masks the index by capacity minus one. These checks bound every enabled slot. |
| Shared execution engine | 9 | 5 | Three statements implement a fallback after opcode validation and dispatch. Six implement EventFull at preparation or publication, or EventConfiguration at publication. See the event lifetime discussion below. |
| AXI atomic return | 2 | 2 | This 64-bit memory port does not receive a 64-bit old value in two 32-bit beats. The [collector](../../rtl/src/dma/memory/axi/atomic_return.veryl) reaches 49/49 lines on the separately measured 32-bit memory, Atomic64 profile. |
| Write FIFOs and mailbox edge detectors | 16 | 16 | Both [write FIFO](../../rtl/src/dma/memory/axi/write.veryl) clear inputs are tied low. Each contributes five controller clear statements and one output-data clear. The four edge detectors in the request/response mailbox also have their optional clear tied low. Reset has a separate path. |
| DMA and AXI-Lite configuration checks | 3 | 3 | Three initialization failures require an illegal command depth/ID width combination, mismatched register address widths, or an unsupported AXI-Lite data width. |
| Other branches | 0 | 4 | One each in CopyWindow (return-channel range fallback), CopySegments (implicit case default), the AXI read endpoint (saturated beat count with RLAST still absent), and the AXI-Lite AR slice (occupied read address held across a clock). The last is a candidate for legal read/write contention. |
| **Total** | **78** | **78** | |

### Can an event ring fill before its stopping error is published?

1. Reset clears both cursors. The event producer has one writer. It advances on the final successful write response. A software consumer update can advance by at most the current occupancy. Until the first publication that occupancy is zero, including on a one-entry ring. [Ring registers](../../rtl/src/dma/control/registers/bank/channel/ring.veryl)
2. Every transition into `PrepareEvent` sets the channel's stopped bit. Arbitration excludes stopped channels. The owner can finish publishing this error, but consuming it or toggling enable cannot admit a second command. Reset clears both the stop and the ring. A one-entry ring **can** be full after publication. An architecturally submitted second stopping command cannot encounter that occupancy in the same reset interval. [Engine](../../rtl/src/dma/execution/engine.veryl)
3. Enabling the channel latches `configured` until reset. Writes changing the event base or capacity are rejected even after disabling the channel. Invalid initial geometry is reachable because enable checks the command ring. Once event preparation accepts valid geometry, each masked slot's exclusive end is bounded by the validated ring end. Software cannot invalidate that geometry between the event fragments. [Channel owner](../../rtl/src/dma/control/registers/bank/channel/channel.veryl), [MMIO checks](tests/dut/ring.svh)
4. A low `event_ready` also covers blocked or cleared registers. Channel reset takes priority over preparation and publication. Global reset closes every owner and prevents regrant until all owners clear. A protocol-error receipt inhibits issue and releases the grant before the registered device fatal blocks the ring. If a write is already outstanding, its receipt still discharges reset debt. Disabling an otherwise healthy channel can stall issue without changing ring capacity. [Global control](../../rtl/src/dma/control/control.veryl), [event priority scenarios](results.md#event-write-ordering-and-recovery)

These arguments cover legal software updates and the implemented bus failure paths. They assume the endpoint returns each accepted burst to its retained owner and row. An internal custody violation has its own device-fatal path. Evidence about legal occupancy alone cannot justify excluding every false-readiness bin under arbitrary internal corruption. Keep the integrated bins in the report.

## Conditions that merit directed stimulus

RingRegisters contributes 169 condition misses, ChannelRegisters 89, CopyEngine 85 and ChannelFetch 56. Together they account for 399 of 597. Even one expression can contain different cases. For example, in the ring readiness expression URG asks for `!blocked` true while `!clear` is false. The [channel owner](../../rtl/src/dma/control/registers/bank/channel/channel.veryl) includes `clear` in `blocked`, making that term combination impossible. In contrast, software can vary several terms in the ring geometry expression independently.

The baseline invalid-event-geometry scenario sets capacity to three. This exercises the power-of-two check. The following independent term failures were missing on **every event-ring instance** in both baseline configurations. In a separate eight-channel simulation, frontdoor MMIO programmed one failure at a time before enable, read back both fields, then submitted a stopping command.

| Configuration | Isolated false term | Effect checked |
| --- | --- | --- |
| Valid event base plus one, ordinary capacity | Base alignment | Channel fatal reason is EventConfiguration |
| Highest aligned event base, ordinary capacity | Exclusive end fits in 64 bits | Same fatal reason, without publishing an event |
| Ordinary event base, power-of-two capacity with only bit 31 set | Capacity high bit is clear | Same fatal reason, without advancing the ring |

For **each** case the checker required that fatal reason, zero event producer, an untouched event-backing sentinel and an unwritten successor Fence. Seeds 19 and 41 each passed 24 cases. URG showed all three formerly missing geometry rows covered on all eight instances. This establishes 24 reachable condition bins. The experiment used a separate testbench executable and its results are reported separately from the baseline.

### Regression follow-up

- The [event geometry scenario](tests/dut/fatal.svh) now checks five independently programmed configurations on every channel: zero capacity, a non-power-of-two capacity, the capacity high bit, a misaligned base and an overflowing end. The software allocation keeps its real address and size throughout. Each trial checks MMIO readback, the fatal reason, the untouched backing and the absence of an event or successor Fence.
- The [fault scenarios](tests/dut/fault.svh) repair the injected fault before writing `RESUME.request=0`. The channel must remain parked with the Fence untouched. Writing one must then allow the original task to complete. Repairing first ensures an erroneous resume cannot hide behind another fault.
- The [AXI-Lite contention scenario](tests/dut/register_strobes.svh) gives the host VIP two outstanding transfers. It waits for the write address and write data to handshake independently before issuing the read. It observes the AR handshake and checks that the earlier write response is still pending one register clock later. It then checks both register values and completes a Copy/Fence. The original VIP limit of one prevented this overlap. The baseline eight-channel AR slice covered 4/5 branches. All three focused profiles covered 5/5.

The focused suite ran six scenarios at seeds 19 and 41 on two and eight channels with 32-bit registers and on three channels with 64-bit registers. Each of the three builds has its own coverage database. The earlier whole-regression totals above retain their original source identities.

### A Fetch address transition hidden by a changed allocation

The eight-channel replay initially lost both directions of channel 2 Fetch address bit 4. In the previous geometry test at seed 41, the Fetch issued reads at page offsets `0xf98`, `0xfd8`, `0xff8` and then `0x000` on the next page. Keeping a correctly sized backing allocation during the new geometry test moved the first fetch to offset `0xf80`. The new trace still crossed the page but kept bit 4 low. The loss was confined to this internal Fetch output; the external memory address bus retained its coverage.

The [command geometry scenario](tests/dut/registers.svh) allocates each channel's command ring and follows MMIO geometry rejection with a checked Copy/Fence. With eight channels, seed 45 issued channel 2 descriptor reads at page offsets `0xfb8`, `0xff8`, then `0x000`, `0x018` and `0x058` on the next page. Both toggle directions were recorded on the same executable. The full stress range was seeds 1 through 64, including the two seeds already in the regression.

## Disposition for structural holes

| Disposition | Evidence and scope |
| --- | --- |
| Eligible for a configuration-specific waiver | The opposite-direction cursor assignments are constant branches in each ring instance. Both directions run in their respective owners. The unused clear paths are tied low at the FIFO and mailbox integrations. The fixed external attributes and ID encodings below can likewise be reviewed by signal, bit, direction and profile. These facts concern the instantiated hardware; the shared cell retains its other uses. |
| Credit a direct component or configuration test | Credit the split Atomic64 return in the 32-bit memory profile and the two same-cycle burst-row reuse arcs in the [directed window test](../../rtl/src/tests/execution/window_reallocation.veryl). Keep each witness attached to the configuration and interface that can generate it. Invalid elaboration checks belong in negative configuration tests, separately from successful traffic. |
| Verify the invariant at its boundary | For command Fetch, let `i = cursor & (capacity - 1)`. Given accepted geometry, `i + 1 <= capacity`, so the exclusive entry end is at most the exclusive ring end already checked at enable. The [MMIO rejection test](tests/dut/registers.svh) exercises invalid geometry. The [bound assertion](tb/dut.sv) checks every reservation for address overflow; a separate cover property witnesses that each channel actually reserved. In the eight-channel focused suite these had **292 real successes, 292 witness matches and zero failures** across all eight channels. This is a simulation check of the invariant, not exhaustive formal proof. |
| Unreachable with the current opcode set | An unknown opcode (e.g. `0xff`) fails [encoding validation](../../rtl/src/dma/execution/descriptor.veryl) and raises channel fatal `CommandRead`. A correctly encoded Timestamp with no timer raises an `Unsupported` event in the word-operation branch. Both have [frontdoor tests](tests/dut/descriptor.svh). The later [`opcode != COPY` fallback](../../rtl/src/dma/execution/engine.veryl) follows handlers for the eight other accepted opcodes. Only Copy can reach that comparison today. A future opcode accepted by the validator but omitted from dispatch could reach the fallback. |
| Credit the observation at its actual boundary | The register-owner test checks read-only producer, consumer credits and clear. At the engine port, a full ring produces EventFull and zero capacity produces EventConfiguration, at preparation and again with the offer stalled. Each case checks that releasing bus ready issues no write or publication. These inputs exercise the defensive hardware action separately from MMIO reachability. The model also tests internally preloaded full and corrupt rings. [Ring unit test](../../rtl/src/tests/registers/ring_registers.veryl), [engine test](../../rtl/src/tests/execution/event_publication.veryl), [model test](../../model/modeling/crates/dma/src/stages/tests.rs) |
| Classify the remaining endpoint and walker branches | The SG walker handles all eight encodings of its three-bit phase. The eight-channel profile uses all eight encodings of the three-bit return channel. The ordinary read endpoint can saturate its beat counter if a slave withholds RLAST beyond the issued length. The [endpoint regression](../../rtl/src/tests/memory/errors.veryl) drives excess beats and requires a protocol error attributed to the original owner. |
| Preserve an open obligation | The eleven missing burst-row arcs per row have issue/receipt ordering arguments in the [FSM review](fsm-holes.md#burst-rows). Revisit those arguments if issue, return retirement or reset ownership changes. |

The reported code totals retain the standard DMA scope and all raw FSM transitions. These dispositions add no coverage exclusions.

## Assertion witnesses

The integrated reports record zero assertion failures. Five hold-until-accepted checks had no stalled sample on either primary configuration. Two observe the internal register request/response interface, two observe the request/response mailbox outputs, and one observes the response crossing's output. An external AXI stall or an overlapping register transaction need not stall one of these internal interfaces. These five assertions remain enabled and have no non-vacuous stall credit in this regression.

At eight channels, the scoped discard assertion fired on channels 0 and 7. The UVM maintenance scenario parks those two owners to check the combined failure bitmap. Channels 1 through 6 had no discard antecedent. A separate native test parks all eight owners with **the same context selector** and then sends one-hot Abort requests. At each completion it checks the complete parked bitmap, absence of retry and event publication, and acceptance of a fresh Trap on exactly the released channel. Both native simulator backends passed. In an isolated mutation, selecting channel 2 also discarded channel 3. The test rejected it at the parked-bitmap check. This tests every channel mask bit on the shared engine while preserving the measured UVM assertion counts. [UVM scenario](tests/dut/maintenance.svh), [engine test](../../rtl/src/tests/execution/abort_scope.veryl)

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
