# Whole-DMA FSM holes before native atomics

At `38a821eb`, the two-channel merge covered 241/470 extracted transitions.
The eight-channel merge covered 937/1,838. In each physical burst row the same
14 of 28 transitions were hit. Thus 14 × 64 = 896 of the 901 misses on eight
channels (224 of 229 on two) come from one replicated transition set. The other
five belong to context maintenance. All six burst-row states were visited.
The [regression results](results.md) identify the immutable designs and seeds.

## Burst rows

The table accounts for all 14 missing transitions of one row. Each transition
names the state **before and after a clock edge**. The issue selector reads the
pre-edge state; several assignments can target a row, and head retirement and
tail allocation have final priority. See [CopyWindow](../../rtl/src/dma/execution/copy/window.veryl).

| From → to | Count per row | Condition to check |
| --- | ---: | --- |
| Free, Done, Write, Writing → Reading | 4 | Only a read issue selected from the Read mask sets Reading. Allocation into Read cannot issue that new row on the same edge. |
| Free, Read, Write → Done | 3 | A successful receipt for a Writing row sets Done. The receipt checks the previous owner state. |
| Free, Done, Read → Writing | 3 | A forwarded write requires a successful return for a Reading row. Buffered data must have been prepared from an owned Write row. The retained RAM read cannot confer write ownership on a different row. |
| Read → Write | 1 | A Copy read must first enter Reading and return data. Fill allocates directly into Write only from available or retired storage. |
| Reading → Free | 1 | Software reset and cancellation drain accepted reads before clearing storage. A raw power reset can clear all flops; the published scenario suite applies it at startup. |
| Done → Read, Done → Write | 2 | When head and tail coincide, a stored success can retire and the same edge can allocate the row for the next Copy or Fill chunk. |

The last two transitions have a directed component witness. With a two-row
window full, return the second tagged write receipt first, then the head
receipt. The second receipt stays resident until in-order retirement catches
up. With more payload pending, both tags reappear on consecutive cycles at
the next two payload addresses. The test checks both Copy and Fill through
the real window port. [Directed test](../../rtl/src/tests/execution/window_reallocation.veryl)

This witness deliberately changes **internal tagged receipt order**. At the AXI
boundary all ordinary payload writes for one channel use one ID. B responses
for that ID follow AW order. Reversing those B responses in a system test would
violate the port contract. The whole-DMA merges hit Writing → Read/Write via
same-edge head B and reuse. A legal integrated trace that stores a non-head
completion and later reallocates that same row on its retirement edge remains
open. The component witness adds no hits to the integrated coverage.

## Context maintenance

Busy → RingBound is excluded by admission: only a new request accepted while
idle or holding a terminal result checks a ring binding. While Busy, the owner
can report Success or ChannelStopped. Busy, Success, RingBound and
ChannelStopped → Idle are cold-reset assignments. A software channel reset
does not reset the maintenance block. All five edges remain in the extracted
denominator. [Maintenance owner](../../rtl/src/dma/execution/maintenance.veryl)

These classifications retain the original report and do not waive any edge.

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
