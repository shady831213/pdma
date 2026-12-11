# AXI protocol coverage

The register interface accepts requests from the host. The memory interface
issues requests for descriptor fetch and command execution. The review selects
native AMBA VIP bins for each role and checks the DMA's behavior in the
scenarios that generated the traffic. The seven PDMA functional covergroups
continue to measure command, channel and recovery behavior independently.

| Interface | Required VIP observations | Why they matter |
| --- | --- | --- |
| Both | VALID earlier than READY, and READY earlier than **or coincident with** VALID, on AW, W, B, AR and R. Both strict orders of AWVALID and WVALID. | Each channel can apply backpressure independently. Write address and data can arrive in either order. |
| Register | Minimum, middle and maximum BVALID-to-BREADY and RVALID-to-RREADY delay bins. | The register frontend must retain a response until the host accepts it. |
| Register | All-zero, full and both alternating WSTRB masks at the configured width. | Software can issue an empty write. Partial lanes that fail to supply a complete register word must return the expected error and preserve the old value. |
| Memory | A low-byte-only WSTRB and a full-beat WSTRB. | The write datapath must preserve neighboring bytes on short writes and use all lanes of full beats. Task-level data checks verify the result. |
| Memory | Two different outstanding ARIDs or AWIDs and a positive out-of-order response depth of one in each applicable direction. | The endpoint must route a response using its ID while another owner still has work outstanding. |
| Both | OKAY, SLVERR and DECERR independently on R and B. The memory checks select ordinary INCR transactions by type, burst, length and response. | Read and write failures take separate paths. An atomic response cannot satisfy an ordinary transfer check. |
| Memory | Every ordinary INCR length from one beat through the configured burst limit within a 4 KiB window, crossed with OKAY in each direction. | Exercises the endpoint's full bursts, splits and short tails. Page-boundary scenarios and byte guards check the actual data. |
| Memory | Two outstanding execution reads and two outstanding writes of channel 0's engine ID (1), when slots and directional credits both exceed one. | The endpoint must preserve order within one ID while other owners can progress. A separate AR/R pin counter observes channel 0's Fetch ID (0). |
| Memory with native atomics | Request class × operation × burst × AWSIZE for Store Add/Clear/Xor/Set, Swap and Compare. Compare requires both INCR and WRAP. | Compare carries two operands. Its AW shape can be shared by two operand widths. The pin check identifies the width and which half of the operand pair the target occupies. |

The different-ID and out-of-order requirements need at least two credits in the corresponding direction.
Fetch and execution have distinct read IDs. Write-ID diversity requires at
least two channels. Inactive bus widths, arbitrary write masks and burst modes outside
the selected interface contract do not enter the denominator. On the qualified
two- and eight-channel 32/64-bit register/memory profiles the selection yields
28 requirements per physical AXI-Lite port and 52 for memory. A managed
build measures the Work and Admin masters independently. The 64/128-bit profile has two more
distinct Compare request shapes. Disabled atomic widths contribute no goals.
The subset uses no VIP coverage waivers.

## How a hit is counted

`coverage/report/review_axi.py` reads each register master and the memory
slave monitor's instance pages in the native merged report. A bin passes when at least one shape of
that monitor reaches its own `AT LEAST` count. Counts from different shapes or
ports cannot be added to meet a threshold. The JSON preserves the raw counts
and thresholds. A missing required instance, point or bin fails the review.
The merge fingerprint and a digest of the native group detail bind these
measurements to the population of passing simulations. A cross must hit the
exact tuple on the instance page. For ordinary SLVERR or DECERR, any one
observed INCR length suffices; the JSON lists the matching native rows.

The pin checks use logs from that same population. The multichannel Copy test
must observe an RLAST overtaking an older request of another ID. For multibeat
reads it must also observe a switch of RID after a nonterminal beat and at
least two distinct partially delivered bursts in one passing run. An ID starts
counting as partial on its first accepted nonterminal R beat and stops on its
RLAST. The reordered-B reset test must observe a B overtake. Its scenario
checks the old channel stays reset-busy and the peer's data and Fence complete
while the old B is held. If the profile allows multiple reads and prefetches,
the Copy or Fetch-pressure scenario must also have two accepted ID 0 reads
awaiting RLAST at once.

Atomic scenarios record accepted AR, AW, R and B handshakes. The reviewer
matches both return channels independently by ID and issue order, including
ordinary transactions ahead of an atomic. Store requires B. Swap and Compare
require B and the expected number of R beats ending in RLAST. Successful
operations must complete at each enabled operand width. Compare must hit both
address halves. Two directed Exchange scenarios at the widest enabled width
require (R SLVERR, B SLVERR) and (R OKAY, B SLVERR), respectively. Responses
from different operations cannot satisfy a pair. Power reset discards partial
pairs. A missing return at trace end fails review. The JSON records each
sample's scenario, seed, ID, operand width and actual return codes.

## Diagnostic bins

* The native read-interleaving-depth group has four bins for values 1 through
  4. In the qualified VIP version the counter can go negative on legal
  consecutive bursts of the same RID. It decrements at burst ends and only
  increments on a later first beat when the RID differs from the preceding
  beat. The report retains all four native counts. Interleaving qualification
  uses R handshakes and the set of partially delivered RIDs. The measured
  counter and wire sequence are recorded in [results](results.md#amba-vip-protocol-subset).
* The native read/write handshake-delay groups measure intervals between
  transactions, such as the time from one AW handshake to the next. The JSON
  names each unhit interval. The serialized register service and the
  pipelined memory port produce different spacings. Treat misses as leads
  for a specific throughput or queueing requirement. The immediate handshake
  ordering and register response backpressure in the table have their own
  required bins.

The native atomic R-response cross misreported an observed Swap SLVERR as
OKAY in a directed replay. Reporting that cross as an error-path requirement
could credit a success that never occurred. Keep the native request-shape
crosses and use the actual return channels for this check.

For strict READY-before-VALID versus simultaneous assertion, use a wire check
if the distinction is a requirement. The native per-channel ordering bins count
equal assertion cycles on the READY side. The separate AWVALID/WVALID timing
points use strict inequalities in both directions. Interface modes such as
exclusive access and unrelated cache or protection attributes add no useful
denominator to the current PDMA profiles.

The [register stimulus](tests/dut/registers/register_strobes.svh) checks response codes
and register readback. The [pin probe](env/coverage/axi_activity.sv) observes
the external memory handshakes. Run `python3 verification/dma/coverage/report/axi_review_selftest.py`
to check port attribution, shape thresholds, profile selection, report provenance
and pin witness integrity. [Measured results](results.md)
