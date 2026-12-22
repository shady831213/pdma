# Whole-DMA FSM coverage

## Typed slot ports

After the cursors moved into a separate module, the coverage tool extracted
one additional `Write → Read` arc per physical row. The number of observed
transitions stayed the same. The [window proof](#burst-rows) excludes that
arc on every row of each of the seven builds.

| Channels | Rows | Observed / extracted | Previously reviewed misses | Additional proven misses |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 16 | 261/486 | 209 | 16 |
| 3 | 24 | 385/722 | 313 | 24 |
| 8 | 64 | 1,005/1,902 | 833 | 64 |

The earlier review accounts for thirteen missed transitions per row and
one admission-only maintenance transition per build. Its original counts
are retained below.

## Reset during live traffic

The expanded whole-DMA regressions reach **261/470** extracted transitions on
two channels and **1,005/1,838** on eight. Every one of the 16 or 64 physical
burst rows adds `Reading → Free` on cold reset, and the maintenance machine
adds `Busy → Idle`. The remaining raw misses have the same pattern in both
configurations:

| Owner | Missing per instance | Two channels | Eight channels |
| --- | ---: | ---: | ---: |
| Burst row: transitions excluded by issue/receipt/retirement rules | 11 | 176 | 704 |
| Burst row: same-cycle reuse from Done, witnessed at the component port | 2 | 32 | 128 |
| Maintenance: Busy → RingBound, a result selected at admission | 1 | 1 | 1 |
| **Total missing** | | **209** | **833** |

The [burst-row analysis](#burst-rows) explains the distinction between the
component witnesses and legal integrated AXI traffic. All raw denominators
are retained. These classifications are based on the current RTL and
protocol ordering; they are not a formal reachability proof.

Software channel reset owes a response for each accepted transaction.
Coordinated cold reset resets the AXI peer as well. Holding a read across
these two boundaries therefore exercises different hardware behavior.

- The [active power-cycle test](tests/dut/channel/active_power_cycle.svh) observes
  an accepted payload AR, holds its R, and admits a Drain before requesting
  cold reset. With independent assertions by the three testbench clock groups,
  seed 41 could reset one side of an asynchronous FIFO while the other side
  continued accepting traffic. The platform now asserts reset across the DUT
  and both AXI peers together. Each domain still releases on its own clock.
  The FIFO custody checker stays enabled.
- The [SG reset test](tests/dut/copy/sg_reset_receipt.svh) instead issues a channel
  reset through MMIO. On configurations with a second channel and a second
  read credit, the peer completes its first payload read and starts walking
  its next source entry while the original channel still owes a list read.
  Software observes reset completion after returning that old read, checks the
  peer's full destination at its Fence, and reuses the reset owner for a fresh
  Copy. A single-channel configuration checks the drain and reuse directly.

Two independent mutations distinguish the two ownership obligations. Clearing
the read debt of the *selected* channel, instead of the returning channel,
left the old owner's reset busy. Updating the shared scratch record from a
foreign return instead led the peer to issue a payload read at address
`0x10`. The MMIO timeout and the address permission checker respectively
detected these failures at seeds 19 and 41 on the two-channel build.

The point of injection matters. A scratch write during the peer's preliminary
list validation can be masked by the later payload walk. In an isolated
two-channel experiment, removing the return-identity guard still passed that
earlier test at seeds 19 and 41. Injecting during the payload walk instead
caused an unauthorized payload read in both runs. This comparison uses the
platform's existing address permission checker. No forced internal state or
mutant simulation contributes to integrated coverage.

## Interpretation of the remaining code holes

The two measured 64-bit profiles cannot exercise the upper half of an
Atomic64 return split over a 32-bit bus. The separate 32-bit-memory,
Atomic64-only run covers all 49 instrumented lines of that return owner.
Its database is kept separate. Some other line holes are elaboration
failures, unused clear branches in instantiated cells, or defensive checks
behind an earlier admission check. For example, ring enable validates the
entire command-ring extent before Fetch checks the selected entry.
[Ring geometry](../../rtl/src/dma/control/registers/channel/ring.veryl)
and [descriptor Fetch](../../rtl/src/dma/datapath/fetch.veryl).

The integration also fixes several external fields. AXI4-Lite has no
transaction ID, the memory endpoint drives fixed protection/QoS/lock
attributes, and an eight-beat profile cannot toggle the high burst-length
bits. The supported Atomic encodings leave `AWATOP[3:2]` fixed. These bits
remain in the port-toggle denominator. Residual condition and internal
toggle counts have no blanket unreachability claim.
[AXI read](../../rtl/src/dma/memory/axi/read.veryl) and
[AXI write](../../rtl/src/dma/memory/axi/write.veryl).

## Original per-instance baseline

At `38a821eb`, the two-channel merge covered 241/470 extracted transitions.
The eight-channel merge covered 937/1,838. In each physical burst row the same
14 of 28 transitions were hit. Thus 14 × 64 = 896 of the 901 misses on eight
channels (224 of 229 on two) come from one replicated transition set. The other
five belong to context maintenance. All six burst-row states were visited.
The [regression results](results.md) identify the immutable designs and seeds.

## Burst rows

The [window proof](coverage/window_ownership.py) checks the added
`Write → Read` arc on the emitted RTL. Its query asks whether any row,
including one in an unselected channel, can make that transition in one
edge. The only state assumption is the separately proven owner range.
The proof checks the Read and Write encodings against the issue masks for
each selected channel and requires a satisfiable `Write → Writing` control.
That control demonstrates an allowed step in the extracted model.

A row in Write has data waiting for a write request. Allocation requires
a free row or the exact retiring head. Only Done and a Writing head with a
successful receipt can retire. A failed read can restore Read from Reading.
None of these paths allow a pending Write to become Read. Reset and clear
put the row in Free.

The table accounts for the 14 missing transitions per row at the original
baseline. Each transition
names the state **before and after a clock edge**. The issue selector reads the
pre-edge state; several assignments can target a row, and head retirement and
tail allocation have final priority. See [CopyWindow](../../rtl/src/dma/datapath/execution/copy/window.veryl).

| From → to | Count per row | Condition to check |
| --- | ---: | --- |
| Free, Done, Write, Writing → Reading | 4 | Only a read issue selected from the Read mask sets Reading. Allocation into Read cannot issue that new row on the same edge. |
| Free, Read, Write → Done | 3 | A successful receipt for a Writing row sets Done. The receipt checks the previous owner state. |
| Free, Done, Read → Writing | 3 | A forwarded write requires a successful return for a Reading row. Buffered data must have been prepared from an owned Write row. The retained RAM read cannot confer write ownership on a different row. |
| Read → Write | 1 | A Copy read must first enter Reading and return data. Fill allocates directly into Write only from available or retired storage. |
| Reading → Free | 1 | Software reset and cancellation drain accepted reads before clearing storage. Coordinated cold reset can clear a row with an outstanding read. The active-restart scenario holds payload R responses through simultaneous reset assertion at the DUT and its AXI peers. |
| Done → Read, Done → Write | 2 | When head and tail coincide, a stored success can retire and the same edge can allocate the row for the next Copy or Fill chunk. |

The last two transitions have a directed component witness. With a two-row
window full, return the second tagged write receipt first, then the head
receipt. The second receipt stays resident until in-order retirement catches
up. With more payload pending, both tags reappear on consecutive cycles at
the next two payload addresses. The test checks both Copy and Fill through
the real window port. [Directed test](../../rtl/src/tests/execution/window_reallocation.veryl)

This witness changes **internal tagged receipt order**. The integrated design
places further constraints on the two reallocation arcs:

- During a fault-free Copy, the window issues the oldest readable row first.
  Same-ID R returns preserve this order. A returned row bypasses the RAM only
  when there is no older buffered or prepared write. Buffered writes and Fill
  both select from the head in ring order. The shared engine retains the Copy
  grant while its ordinary bursts are outstanding.
- Payload writes for this channel use one AXI ID. The terminal B is associated
  with the oldest outstanding write of that ID. A successful head B retires
  its row on the same edge, even under request backpressure. With another
  burst ready to allocate, the observed transition starts in Writing.
- Following a fault, later in-flight writes can succeed and stay in Done. The
  window parks after draining accepted traffic. On Resume, `recovering`
  prevents allocation until every retained row has first reached Free.
  A stopping error or cancellation also gates allocation; reset clears the rows.

These ordering and recovery rules explain why the component trace does not
carry over to the current integration. This is a source-level reachability
argument. The raw integrated denominator retains both arcs for every row.
See the [window and row arbitration](../../rtl/src/dma/datapath/execution/copy/window.veryl),
[execution grant](../../rtl/src/dma/datapath/execution/engine.veryl) and
[`KeyedSlotPool` instance in the write lane](../../rtl/src/dma/memory/axi/write.veryl).

## Context maintenance

Busy → RingBound is excluded by admission. Only a new request accepted while
idle or holding a terminal result checks a ring binding. While Busy, the owner
can report Success or ChannelStopped. Busy, Success, RingBound and
ChannelStopped → Idle are cold-reset assignments. A software channel reset
preserves the retained result. [Maintenance owner](../../rtl/src/dma/datapath/execution/maintenance.veryl)

The [power-cycle scenario](tests/dut/context/maintenance_power_cycle.svh) reaches each
of the three terminal results on the platform port. It checks the result and
failed bitmap after software resets and ring teardown, then re-enters the UVM
reset phase. After each cold restart it checks ready, Idle, a clear bitmap
and a new Copy/Fence. The [active-restart scenario](tests/dut/channel/active_power_cycle.svh)
covers Busy → Idle separately. It observes an accepted payload AR, holds R,
and submits Drain for that Copy's source context. The old allocation survives
all three reset pulses. After reboot the test checks the maintenance port,
old destination, event producer and Fence, then completes a new Copy/Fence on
the same channel.

These classifications retain the original report and do not waive any edge.

## Quiescent cold restart and retained Fill writes

With both atomic widths enabled, the two-channel integration hit **244/470**
transitions and the eight-channel integration hit **940/1,838**. All three
terminal maintenance returns to Idle appear in the reports from that checkpoint,
bringing that machine to 12/14. The remaining two arcs are Busy → RingBound
and Busy → Idle. Each burst row still hits the same 14/28 arcs, and each
channel's separate error-code machine hits 4/4. This accounts for all 226
two-channel misses and all 898 eight-channel misses.

The [Fill test](tests/dut/commands/fill_late_receipt.svh) holds responses until the
first two writes have issued, faults the first and permits the second to
succeed. After FaultStatus reports suspension, software verifies that the
failed burst is unchanged and marks one byte of the successful burst.
After Resume and Fence, the checker compares the entire destination,
including that byte. This exercises retained successful writes behind a
fault under legal same-ID AXI response ordering.

Two isolated changes to DUT behavior were rejected at both seeds 19 and 41.
Clearing a retained RingBound result on channel shutdown tripped
`MAINT_RETAIN`. Reissuing Done rows on Resume overwrote the marked byte and
tripped `TASK_DATA` at destination offset 64. The mutants contributed no
coverage. [Whole-DMA results](results.md#dual-width-axi5-verification-closure)

## Two-channel Atomic32 comparison

The native Atomic32 run with 80 scenarios at seed 19 hit 213/470 extracted
transitions. Comparing the exact row and transition names against the previous
two-channel multi-seed merge accounts for all 28 fewer hits. The names and
denominators of the extracted row and maintenance FSMs are unchanged.

| Previously hit transition absent at seed 19 | Rows |
| --- | ---: |
| Read → Free | 10 |
| Reading → Read | 9 |
| Reading → Write | 5 |
| Write → Free | 3 |
| Writing → Write | 1 |

Each count is a physical row missing that edge. These edges already have
integrated witnesses in the previous design. The single-seed difference alone
cannot establish a change in reachability.

Repeating the four established stress cases (window reset, window replay,
W-first fault and patterned Fill) with their 12 earlier seeds added 48
passing runs. Merging those runs with seed 19 on the **same executable**
restored all 28 arcs. The resulting 241/470 agrees with the baseline for
each individual FSM and each named missing edge, including all 16 rows.
The two component-level reallocation witnesses remain outside that total.

## Dual-width native atomics

On the two-channel Atomic32/Atomic64 executable, seed 19 covered 213/470
transitions across 81 scenarios. All 19 extracted FSMs had the same named
missing edges as the Atomic32 seed-19 run. Merging the 48 targeted row runs
from the same executable raised this to 241/470. Comparing all 19 machines
against the Atomic32 multi-seed merge again gave identical missing-edge
sets. The two command widths exercise the existing WordIssue/WordReturn
path. Multi-beat atomic return behavior is checked directly at the AXI and
receipt interfaces, including peer R traffic between the two old-value
beats. No exclusions were applied.
