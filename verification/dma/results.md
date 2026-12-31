# Scenario-level verification checkpoints

The checkpoints identify the RTL and verification sources used for each
measurement. Replay a historical checkpoint with the corresponding revision
so that the generated hierarchy, testbench bindings and reviewed points match.

## Shared cell upgrade and managed drain, 2026-12-30

All three projects resolve `my_common_cell` 0.6.0 and
`my_generic_tech_cell` 0.4.0 from the [upstream releases](../../rtl/README.md).
The baseline was [`df53e413`](https://github.com/shady831213/pdma/commit/df53e4138efe7645f8700fc3008312a1001b067a).
At fixed PDMA sources, the old and new pins produced identical hardware
fingerprints for the seven DMA profiles. The new shared FIFO bank has no
instance in these designs. Fetch reserves an entry before the read returns.
Copy retains per-channel capacity and supports retirement and reuse in one
cycle. Both retain their existing storage and ownership protocols.

| Profile | Hardware fingerprint | Passed runs | Functional bins | Selected AXI VIP bins | CDC reviewed | RDC reviewed |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | `b773056e1c28` | 306 | 121/121 | 68/68 | 36 | 2640 |
| Direct 2 × 64 with atomics | `a594d48319d9` | 290 | 125/125 | 80/80 | 36 | 3107 |
| Managed 2 × 64 | `8ab200308330` | 291 | 125/125 | 108/108 | 43 | 3113 |
| Managed 3 × 128 | `02f7c8b3fc7f` | 353 | 138/138 | 96/96 | 43 | 3159 |
| Direct 8 × 64 | `1588a54916bf` | 451 | 233/233 | 80/80 | 36 | 8254 |
| Managed 8 × 64 | `417d5750175e` | 451 | 233/233 | 108/108 | 43 | 8260 |
| Managed 8 × 512 | `fc5d2e46497f` | 466 | 233/233 | 110/110 | 43 | 8326 |

The first matrix used testbench fingerprint `81f5b8d553c6`. All 2,608
positive runs and 35 bench self-tests passed. All 63 mutations were rejected
with the expected diagnostics. Each profile passed register credit, frontend,
admission and window ownership proofs. The admission proof now retains the
drain acknowledgement through the last channel clear. Cutting that state
could previously create an impossible loss of a scatter-gather grant on
both package versions.

The initial two-channel split review left four port transitions open.
The [standalone drain analysis](coverage-holes.md#how-to-read-a-reviewed-point)
accounts for the fixed request and acknowledgement. Separate subsystem
tests exercise both lines. After review, no line, condition, branch, FSM
or port toggle points remained open. Internal toggles remain diagnostic.
Of 729 assertions, 678 fired directly and 51 stall checks had companion
witnesses. All seven profiles passed the coverage review self-tests.

After moving the [passive payload monitor](../dma_vip/checking/performance.svh)
into the shared VIP, we rebuilt all seven testbenches. The second matrix
used fingerprint `a2626202ddf6`. For each profile we compared the planned
tests and seeds, actual results, mutation diagnostics, functional bins,
assertions and code coverage counts. They matched the first matrix,
including internal toggle counts. The table counts each scenario once.

The 14 DMA crossing checks had zero unresolved findings. Compared with
the preceding Work synchronization checkpoint, the review policies changed
only their RTL and design fingerprints. The [complete subsystem](../../impl/subsystem/README.md)
has separate crossing reviews and a [separate regression](../subsystem/README.md).

### Mapped setup with managed drain, 2026-12-31

The seven profiles above used the released pins, a 1 GHz core and memory
bus, and 500 MHz register clocks. The table reports the 12 nm control-budget
maps at the original constraints. Six passed. The widest profile remains
open. The [optimization sequence](../../impl/dma/README.md#managed-drain-checkpoint)
records the temporary margins and the checks on their removal.

| Profile | Initial core slack (ps) | Extra passes | Core slack (ps) | Minimum crossing slack (ps) | Logic area (µm²) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | 0.0 | 0 | 0.0 | 198.2 | 43,355.013 |
| Direct 2 × 64 with atomics | 0.0 | 0 | 0.0 | 193.9 | 43,900.453 |
| Managed 2 × 64 | 0.0 | 0 | 0.0 | 197.0 | 44,883.137 |
| Managed 3 × 128 | 0.0 | 0 | 0.0 | 164.2 | 81,007.460 |
| Direct 8 × 64 | −28.9 | 10 | 0.0 | 193.1 | 95,884.001 |
| Managed 8 × 64 | −18.7 | 3 | 0.0 | 193.2 | 99,042.030 |
| Managed 8 × 512 | −53.4 | 8 | −2.3 | 148.6 | 285,240.619 |

The two passing eight-channel maps also passed independent database reload
and constraint checks. Across all seven rows, bus slack was 0.0 ps and
the minimum local synchronizer slack was 820.6 ps. A reported zero leaves
no timing margin. These estimates exclude SRAM area, power and intrinsic
delay. Routed timing and synchronizer MTBF remain unqualified.

For Managed 8 × 512 the last fully checked pass in the table had 73 failing
endpoints and −69.9 ps total negative slack. The next optimization reported
−1.6 ps across 50 failing endpoints with −43.1 ps total negative slack.
That result is preliminary. Only the [subsystem comparison](../../impl/subsystem/README.md)
mapped both sets of library pins on identical application sources.

## Per-channel Work synchronization, 2026-12-29

The seven builds use the RTL and shared VIP at
[`b990fe7d`](https://github.com/shady831213/pdma/commit/b990fe7dfae359f0b0f1cbb8194512132c56eec6)
and the [register roles test](tests/dut/registers/ports.svh) at this checkpoint.
The normalized testbench fingerprint starts with `667b4352e70f`. Use this
checkpoint's test and review files when reproducing the results.

The first run missed the `WORK_SYNC` decode on every Direct channel except
channel 0. Managed diagnostics had already walked all registers. The test
now sets and clears each channel's IRQ mask, reads that channel's `WORK_SYNC`
and checks the cleared mask. All seven profiles were rebuilt and rerun.
Every new decode branch was exercised. No exclusions were added.

| Profile | Hardware fingerprint | Passed runs | Functional bins | Selected AXI VIP bins | CDC reviewed | RDC reviewed |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | `14de0d1582d8` | 306 | 121/121 | 68/68 | 36 | 2640 |
| Direct 2 × 64 with atomics | `5a9b7ccec459` | 290 | 125/125 | 80/80 | 36 | 3107 |
| Managed 2 × 64 | `54be9fb6bbb3` | 291 | 125/125 | 108/108 | 43 | 3113 |
| Managed 3 × 128 | `e2816690eb4a` | 353 | 138/138 | 96/96 | 43 | 3159 |
| Direct 8 × 64 | `8f7f8a78a8a5` | 451 | 233/233 | 80/80 | 36 | 8254 |
| Managed 8 × 64 | `84f9bd1fb0ef` | 451 | 233/233 | 108/108 | 43 | 8260 |
| Managed 8 × 512 | `d099f832a244` | 466 | 233/233 | 110/110 | 43 | 8326 |

All 2,608 positive runs, 35 bench self-tests and seven additional directed
register tests passed. All 63 injected failures were rejected. Each
profile passed the register credit, frontend, admission and window
ownership proofs. Of 729 assertions, 678 triggered directly. The
remaining 51 stall checks had nonvacuous companion witnesses.
No line, condition, branch, FSM or port toggle points remained open after
review. Internal toggles remain diagnostic. The coverage review self-tests
passed on default Direct and two-channel Managed.

The last two columns count raw findings matched to reviewed dispositions.
All 14 CDC/RDC checks had zero unresolved findings. The review changed
only the RTL and design fingerprints. Fresh connectivity checks confirmed
the grouped sinks had no loads and the live descriptor outputs had consumers.
The checker rejected stale, mismatched, incomplete and incorrectly grouped
policies. These results cover the DMA core. They do not qualify subsystem
crossings, mapped timing, physical SRAM timing or readback ordering in an
external interconnect.

## Shared DMA verification environment, 2026-12-29

The full regression used the RTL and shared VIP at
[`d4ebaf9d`](https://github.com/shady831213/pdma/commit/d4ebaf9d296ce89aac743b71be2ef5ef5106abf7).
The review scripts recognize three new Direct fingerprints. Moving the
application tops changed the order of two files in the native file list.
All 76 generated RTL files in each Direct profile matched the
[published cell checkpoint](#published-slot-and-stream-cells-2026-12-23)
byte for byte. The review added no exclusions.

| Profile | Hardware fingerprint | Passed runs | Functional bins hit / required | AXI VIP bins hit / selected |
| --- | --- | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | `9504f4833038` | 306 | 121/121 | 68/68 |
| Direct 2 × 64 with atomics | `be2086e7ad2f` | 290 | 125/125 | 80/80 |
| Managed 2 × 64 | `27b45e2afdac` | 291 | 125/125 | 108/108 |
| Managed 3 × 128 | `652e200e3454` | 353 | 138/138 | 96/96 |
| Direct 8 × 64 | `f63043b1d76e` | 451 | 233/233 | 80/80 |
| Managed 8 × 64 | `9feb9006bc44` | 451 | 233/233 | 108/108 |
| Managed 8 × 512 | `d9f19df73f11` | 466 | 233/233 | 110/110 |

All 2,608 runs and 35 testbench self-checks passed. The checkers rejected
all 63 injected errors. Each profile passed the register credit, register
frontend, admission and window ownership proofs. Of 729 assertions, 678
triggered directly and the remaining 51 stall checks had nonvacuous
companion witnesses. Review left no open line, condition, branch, FSM or
port toggle points. Internal toggles remain diagnostic.

The subsequent `WORK_SYNC` register change has separate evidence.
The native suite passed all 59 tests. The register roles and channel reset
scenarios both passed on the default Direct 2 × 64, Managed 2 × 64 and
Managed 8 × 512 profiles. The [subsystem lifecycle test](../subsystem/tests/control/lifecycle_test.svh)
held a Copy write response across a successful Work readback and observed
reset busy until the response was released. The full coverage table above
predates this change.

## Published slot and stream cells, 2026-12-23

The [Veryl lock file](../../rtl/Veryl.lock) now selects
[my_common_cell 0.5.0](https://github.com/shady831213/my-veryl-cells/tree/7a03d12f90b8fd46e14987e73749de4641b54ccd/my_common_cell)
and [my_generic_tech_cell 0.3.0](https://github.com/shady831213/my-veryl-cells/tree/3e0f9682e3938599f089cdd8d6fc8edec7e9db54/my_generic_tech_cell).
Resolving the published packages from an empty cache reproduced this
lock file. The RAM provider and PDMA resolve the same common cell revision.
None of the seven profiles needs a local package override.

Each profile reproduced all 76 synthesizable SystemVerilog files and all
seven package constraint and checker files from the
[burst limit checkpoint](#per-channel-burst-limits-2026-12-23) byte for byte.
The comparison used full project-relative output paths to distinguish
files that share a name. The compiler, configuration and DUT bindings
also matched. Veryl ordered independent files differently after the
dependency paths changed. The table records the fingerprints from the
native file lists in the release builds.

| Profile | Published hardware fingerprint | Previous hardware fingerprint |
| --- | --- | --- |
| Direct 2 × 64 without atomics | `ea94ad315e02` | `2f626e976408` |
| Direct 2 × 64 with atomics | `077d8c9ebc42` | `b98e3a8eed14` |
| Managed 2 × 64 | `27b45e2afdac` | `2a217de76005` |
| Managed 3 × 128 | `652e200e3454` | `b118f7adc3a7` |
| Direct 8 × 64 | `171686358488` | `89ade5dfc63e` |
| Managed 8 × 64 | `9feb9006bc44` | `3662f5de805b` |
| Managed 8 × 512 | `d9f19df73f11` | `44cbb86f2e11` |

The default and Managed 8 × 512 profiles each passed 59 native tests
on each of the two simulator backends. On all seven profiles the full
qualification plans retained the same tests and seeds. A focused rerun
at seed 19 exercised 13 scenarios per profile, including reset, replay,
unaligned transfers and zero-delay throughput. All 91 runs passed and
the checkers rejected all 63 mutations with the expected diagnostics.

All four proof programs passed on each new snapshot. Fresh CDC and RDC
checks accounted for all 280 CDC and 36,859 RDC findings with zero
unresolved. Only the RTL and design digests changed in the seven
[endpoint reviews](../../impl/dma/reviews). The [coverage review](coverage/report/review_dma.py)
retained the same decisions for all 8,395 points across the seven profiles.
The new fingerprints introduce no additional exclusions.

Two source checks still return a nonzero exit status. On the default
profile, `veryl check` reported zero errors and the same 529 warnings
with both dependency sets. `veryl fmt --check` reported the same diffs
in 61 files before and after the pin change.

The full 2,608-run coverage campaign and mapped timing measurements below
belong to their original snapshots. This comparison did not repeat those
measurements with the new file order.

## Per-channel burst limits, 2026-12-23

PDMA `c775d220` uses the same two local package overrides from
[my-veryl-cells at a7fc52e9](https://github.com/shady831213/my-veryl-cells/commit/a7fc52e9d3be9bbd3b9afabcb55b51876fc10eab)
as the [typed slot checkpoint](#typed-slot-ports-local-integration-review-2026-12-18).
The [Copy window](../../rtl/src/dma/datapath/execution/copy/window.veryl)
computes the capacity and remaining-length minimum for each channel
before selecting the owner. Prefix selection, cursor updates and issue
remain shared. Only the granted channel advances on allocation. This
keeps the same storage, backpressure and pipeline latency.

### Regression and crossing checks

Both native backends passed 59 DMA tests each. The seven plans matched
the previous test and seed lists. All 2,608 runs passed and the checkers
rejected all 63 mutations with the expected diagnostics. All four proof
programs passed on each profile.

| Profile | Hardware fingerprint | Runs | CDC reviewed | RDC reviewed |
| --- | --- | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | `2f626e976408` | 306 | 36 | 2,640 |
| Direct 2 × 64 with atomics | `b98e3a8eed14` | 290 | 36 | 3,107 |
| Managed 2 × 64 | `2a217de76005` | 291 | 43 | 3,113 |
| Managed 3 × 128 | `b118f7adc3a7` | 353 | 43 | 3,159 |
| Direct 8 × 64 | `89ade5dfc63e` | 451 | 36 | 8,254 |
| Managed 8 × 64 | `3662f5de805b` | 451 | 43 | 8,260 |
| Managed 8 × 512 | `44cbb86f2e11` | 466 | 43 | 8,326 |

The [source-bound checks](../../impl/dma/reviews) accounted for 280 CDC
and 36,859 RDC findings with zero unresolved. Only the source identities
changed in those reviews. All 1,208 functional bins and 650 selected AXI
VIP bins were hit. Of 729 assertions, 678 triggered directly and the
51 remaining stall checks had nonvacuous companion witnesses.

All new line, condition and branch points were exercised. The 8 × 512
build hit 4,387/4,552 lines, 4,435/4,794 conditions, 1,903/2,063 branches,
1,005/1,902 FSM points and 3,770/3,882 port transitions before review.
No [new exclusions](coverage-holes.md#how-to-read-a-reviewed-point) were
needed. Internal toggles remain diagnostic.

All 105 [bandwidth measurements](../../docs/rtl/performance.md) and all
158 unaligned offset records matched the previous results. The 4, 5, 6
and 7 channel builds passed four cases each. Additional traffic checks
covered 15 randomized copies, ten multichannel runs and ten resets with
reordered write responses. The 8 × 512 build also passed 14 runs with
extra synchronizer latency.

### Mapped setup with per-channel limits

The logic area comparison uses the last
[byte realignment checkpoint](#mapped-timing-and-area-with-byte-realignment)
that met setup on all seven profiles. Both revisions use the same clock
targets, I/O constraints, 0.5 ns crossing budgets, cell restrictions and
RAM loads. The area columns compare each design at its own passing
checkpoint. The [optimization sequences](../../impl/dma/README.md#per-channel-burst-limit-checkpoint)
differ between profiles.

| Profile | Initial core slack (ps) | Extra passes | Final core slack (ps) | Previous area (µm²) | Final area (µm²) | Change |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | 0.0 | 0 | 0.0 | 43,267 | 43,463 | +0.45% |
| Direct 2 × 64 with atomics | 0.0 | 0 | 0.0 | 44,035 | 44,008 | −0.06% |
| Managed 2 × 64 | 0.0 | 0 | 0.0 | 46,397 | 44,816 | −3.41% |
| Managed 3 × 128 | 0.0 | 0 | 0.0 | 80,963 | 81,289 | +0.40% |
| Direct 8 × 64 | −4.9 | 1 | 0.0 | 99,224 | 99,741 | +0.52% |
| Managed 8 × 64 | −15.2 | 3 | +3.9 | 99,413 | 100,033 | +0.62% |
| Managed 8 × 512 | −33.3 | 3 | +1.3 | 281,006 | 286,655 | +2.01% |

All seven maps met setup at 1 GHz for the core and memory bus and
500 MHz for the register ports. The memory bus reported 0.0 ps slack in
each map and the register clocks reported +307 ps. Across the seven maps,
the smallest slack was +160.1 ps on paths with a 0.5 ns crossing budget
and +820.6 ps between local synchronizer stages.

On Managed 8 × 64, the two nominal passes left −2.0 ps and −1.8 ps of
core slack. The third pass brought it to +3.9 ps. Reloading the saved
database confirmed zero violating endpoints and all 5,881 original
constraint statements without path adjustments.

The RAM estimate includes port loading only. SRAM macro area, intrinsic
timing, routed delays and synchronizer MTBF still require physical
implementation data.

### Wide Copy window timing

Moving the per-channel limit ahead of owner selection removes that
selection from the input of both boundary comparisons. The selected limit
still feeds one read prefix calculation. For the 8 × 512 build, the
isolated experiment and the rebuilt working tree had identical generated
HDL, configuration, compiler and IP inputs. Both produced hardware
fingerprint `44cbb86f2e11`.

The two revisions used the same [first three optimization passes](../../impl/dma/README.md#eight-channel-512-bit-checkpoint).
These are core setup results at 1 GHz after restoring the original constraints.

| Step | Typed slots, core slack (ps) | Per-channel limits, core slack (ps) | Violating endpoints before → after | Logic area before → after (µm²) |
| --- | ---: | ---: | ---: | ---: |
| Initial map | −43.1 | −33.3 | 45,526 → 23,456 | 291,781 → 293,157 |
| 1 | −35.7 | −16.1 | 4,872 → 3,651 | 287,776 → 289,168 |
| 2 | −29.2 | −3.3 | 2,924 → 548 | 287,410 → 287,856 |
| 3 | −26.5 | +1.3 | 1,965 → 0 | 286,624 → 286,655 |

At pass 3 the core gained 27.8 ps for 31 µm² of additional logic.
Both designs still had 200,559 sequential cells. The 20 worst paths after
pass 2 ended in ring state on the new design. Independent database reload
confirmed all 30,649 original constraint statements, no path adjustments,
0.0 ps bus slack and +307 ps on both register clocks.

### Alternative slot selection experiment

Two additional 8 × 512 trials calculated the complete read prefix per
channel. One retained the shared slot selector. The other also selected a
read and write slot in each channel before multiplexing the winning offer.
After two nominal passes the first missed setup by 13.9 ps. The second met
setup at 0.0 ps with 269,165 µm² of logic. Neither trial changed pipeline
latency. Each passed the same 466 scenarios and rejected all nine mutations.

The parallel selector trial merits a separate area study. In the initial
maps, the transport hierarchy occupied 97,865 µm² versus 116,197 µm² for
per-channel limits alone. The Copy hierarchy differed by only 2 µm².
Both mappings retained 68,256 queue storage bits. Their register and mux
implementations differed. The result does not establish a portable area
saving from duplicating the selector. Only the per-channel limit change
is part of the seven-profile review.

## Typed slot ports, local integration review, 2026-12-18

The RTL checkpoint is PDMA `6a84c1e8`. It uses both packages from
[my-veryl-cells at a7fc52e9](https://github.com/shady831213/my-veryl-cells/commit/a7fc52e9d3be9bbd3b9afabcb55b51876fc10eab)
through local Veryl dependency overrides. The package versions pinned
at that checkpoint predated the [published slot interfaces](#published-slot-and-stream-cells-2026-12-23).
CC and Cranelift each passed 59 DMA tests. The [write profile test](../../rtl/src/tests/memory/profile.veryl)
now checks that the highest selector bit reaches AWUSER. A separate instance
with undersized address sidebands failed at time zero.

| Channels × memory width | Fetch depth | Copy slots | Seed 19 | Seed 41 |
| --- | ---: | ---: | ---: | ---: |
| 3 × 128 | 3 | 3 | 8 | 8 |
| 8 × 512 | 2 | 8 | 20 | 19 |

All 55 scenario runs passed. Seed 19 alone included `window_write_replay`.
Both eight-channel seeds matched the previous 16 KiB descriptor-to-Fence
measurements of 325 cycles aligned and 365 cycles unaligned.

Admission checks covered these configurations, a two-channel direct
profile, its depth-one Fetch variant and the standard three-channel profile.
Window ownership checks covered the standard two-, three- and eight-channel
profiles. Across these checks, 788 counterexample queries were unsatisfiable
and 36 reachability witnesses were satisfiable. The non-power-of-two profile
also checks that each Fetch head and both Copy cursors stay in range.

The inferred register and memory bit counts stayed unchanged on the
two-channel direct and eight-channel wide profiles.

### Full regression checkpoint

The seven qualification plans matched the previous byte realignment runs
test for test and seed for seed. All 2,608 runs passed. The checker rejected
all nine mutations in each build with their expected diagnostics. All four
proof programs passed on every profile, including the new
[pending write check](fsm-holes.md#burst-rows).

All seven builds passed coverage review. The snapshot column gives the
first twelve digits of the hardware fingerprint. Counts are per build.

| Profile | Snapshot | Runs | Functional | Selected AXI VIP | Nonvacuous assertions | Reviewed points |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | `2cae4603adc6` | 306 | 121/121 | 68/68 | 58/63 | 810 |
| Direct 2 × 64 with atomics | `9b5367e0845c` | 290 | 125/125 | 80/80 | 58/63 | 716 |
| Managed 2 × 64 | `59ae4facf3c8` | 291 | 125/125 | 108/108 | 69/78 | 761 |
| Managed 3 × 128 | `5dceb100b57f` | 353 | 138/138 | 96/96 | 81/90 | 1,007 |
| Direct 8 × 64 | `25f7f4166123` | 451 | 233/233 | 80/80 | 130/135 | 1,700 |
| Managed 8 × 64 | `0b4806b2122c` | 451 | 233/233 | 108/108 | 141/150 | 1,708 |
| Managed 8 × 512 | `929d3c07d370` | 466 | 233/233 | 110/110 | 141/150 | 1,693 |

All 1,208 functional bins and 650 selected AXI VIP bins were hit across
the seven builds. Each of the 51 stall checks without a triggering stall
had a nonvacuous companion witness on the same interface. The coverage
review found no open line, branch, condition, FSM or port toggle point.
Internal toggles remain diagnostic.

At 512 bits the raw counts were 4,358/4,523 lines, 4,386/4,745 conditions,
1,875/2,035 branches, 1,005/1,902 FSM points and 3,770/3,882 external
port transitions. The [slot review](coverage-holes.md#how-to-read-a-reviewed-point)
retains the raw denominators. Across all builds the changes add 712
constant-configuration points, 98 unused clear cases, 14 unmatched
retirement cases, 33 disabled Fetch bypass cases and 264 proven
[row transitions](fsm-holes.md#typed-slot-ports). Three former writer
issue-credit exceptions were removed.

Across the [bandwidth matrix](../../docs/rtl/performance.md), all 105
cycle counts matched that baseline. The separate unaligned sweep matched
the expected read and write beat counts for 158 offset pairs. The extra
four-, five-, six- and seven-channel builds passed four cases each. The
first five-channel compile timed out before simulation. Two independent
fresh builds each passed all four cases.

### Crossing review

The seven source-bound [reviews](../../impl/dma/reviews) closed 280 CDC
and 36,859 RDC findings. The eight-channel 512-bit profile accounted for
43 CDC and 8,326 RDC findings. Every reviewed count matched its exact
destinations and reset scopes.

Moving the Fetch head index into the slot pool exposed an additional
768-bit internal mux output per Fetch instance in the elaborated design.
For each of the 33 instances across these builds the review resolved all
768 output pins individually. Each pin had zero loads and no sequential
endpoint. As a positive control, both stored descriptor rows and the live
head had consumers on every bit. The exclusion covers only the unused
output on each identified instance. A changed elaboration, a connected
sink or a new destination needs another review. The checks do not qualify
post-route timing or synchronizer MTBF.

### Mapped timing and area with typed slot ports

Six of seven profiles meet setup. Managed 8 × 512 remains open. Its
previously qualified configuration and the typed slot candidate have
identical simulation cycle counts, but only the earlier implementation
met the 1 GHz target.

The comparison uses the [byte realignment checkpoint](#mapped-timing-and-area-with-byte-realignment)
as the baseline. The seven profiles have the same clock targets, I/O
delays, 0.5 ns crossing budgets, cell restrictions and RAM loads in both
runs. Core and memory run at a target of 1 GHz and register ports at
500 MHz. The areas below are mapped logic in µm². The RAM model omits
macro area and intrinsic delays. These measurements exclude routing.

First-pass results compare the same synthesis settings before any extra
optimization. Only the core missed setup on the eight-channel builds.

| Profile | Previous core slack (ps) | New core slack (ps) | Previous area | New area | Change |
| --- | ---: | ---: | ---: | ---: | ---: |
| Direct 2 × 64 without atomics | 0.0 | 0.0 | 43,267 | 43,687 | +0.97% |
| Direct 2 × 64 with atomics | 0.0 | 0.0 | 44,035 | 43,975 | −0.14% |
| Managed 2 × 64 | 0.0 | 0.0 | 46,397 | 44,988 | −3.04% |
| Managed 3 × 128 | 0.0 | 0.0 | 80,963 | 81,459 | +0.61% |
| Direct 8 × 64 | −21.2 | −7.3 | 99,192 | 100,141 | +0.96% |
| Managed 8 × 64 | −10.6 | −20.2 | 99,939 | 104,673 | +4.74% |
| Managed 8 × 512 | −36.5 | −43.1 | 288,457 | 291,781 | +1.15% |

The largest relative increase occurred on Managed 8 × 64. The mapped
Copy hierarchy accounted for 3,978 of the 4,734 µm² increase. The design
retained 65,251 sequential cells and gained 9,724 combinational cells.
Hierarchy optimization can move logic across module boundaries, so these
figures cannot isolate the cost of the cursor module itself.

The [extra optimization passes](../../impl/dma/README.md#typed-slot-checkpoint)
used the saved eight-channel databases. The two 64-bit builds met setup.
A fresh process reloaded each database and checked the clock groups, RAM
model, permitted cells and crossing paths under the original constraints.

| Profile | Final core slack (ps) | Final bus slack (ps) | Previous closed area | New closed area | Change | Minimum crossing slack (ps) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Direct 8 × 64 | 0.0 | 0.0 | 99,224 | 98,875 | −0.35% | 189.7 |
| Managed 8 × 64 | +1.1 | 0.0 | 99,413 | 101,972 | +2.57% | 168.5 |

For Managed 8 × 64, two nominal passes improved core slack to −9.2 ps
and −4.2 ps. Two branches started from the latter checkpoint. The first
met setup at 103,628 µm². The second reached −0.7 ps with all 20 worst
paths starting at one execution channel selector bit. Further optimization
brought it to +1.1 ps and saved 1,656 µm² relative to the first branch.
The selected design still has 65,251 sequential cells. Compared with the
previous closed design, the Copy hierarchy grew by 3,073 µm² and the
rest of the design shrank by 514 µm².

#### Managed eight-channel 512-bit setup

Replaying the [same seven passes](../../impl/dma/README.md#eight-channel-512-bit-checkpoint)
on both revisions gave a 16.0 ps loss of core setup slack. The previous
revision met setup at 281,006 µm². The candidate used 283,584 µm²
(+0.92%) with 949 violating endpoints. Both runs started with 200,559
sequential cells. Pass 5 added three on the previous design and one on
the candidate. Both runs allowed duplication on the same three selector
bits. This observation alone does not explain the slack difference.

| Core slack (ps) | Initial | Pass 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Byte realignment | −36.5 | −23.2 | −14.6 | −12.4 | −7.9 | −5.0 | −3.4 | +0.1 |
| Typed slots | −43.1 | −35.7 | −29.2 | −26.5 | −22.1 | −18.9 | −17.3 | −15.9 |

A separate search over optimization settings reached
−4.9 ps with 501 violating endpoints and −1,315 ps total negative slack.
An independent reload reproduced those figures, with 0 ps on the memory
bus, +307 ps on each register clock and all 30,649 constraint statements
preserved. The minimum slack under the 0.5 ns crossing budgets was
163.6 ps. The diagnostic area of 280,818 µm² is 0.07% below the previous
closed area of 281,006 µm². This comparison does not establish area at
equal timing.

#### Isolated Copy window experiment

The 20 worst paths in the −4.9 ps database all started at the execution
channel selector. In a separate build, each channel computed its local
limit from the source and destination capacities, Fill mode and remaining
length. Selection then picked a limit before the shared prefix calculation.
Only the generated Copy window changed. No register stage was added.

| Matched step | Candidate core slack | Experiment core slack | Violating endpoints, candidate → experiment | Logic area change |
| --- | ---: | ---: | ---: | ---: |
| Initial map | −43.1 ps | −33.3 ps | 45,526 → 23,456 | +0.47% |
| One nominal pass | −35.7 ps | −16.1 ps | 4,872 → 3,651 | +0.48% |

After the first map, 17 of the 20 worst paths started at the Admin write
enable. After one nominal pass, eight started at a source cursor bit.
Moving the calculation changes which paths dominate. The experiment still
missed timing. Both native simulators passed 59 tests each. The experiment
is excluded from the seven-profile qualification above.

## Byte realignment, 2026-12-16

The seven source-bound crossing reviews accounted for 280 CDC and 25,368 RDC
findings, including 43 and 5,108 on the eight-channel 512-bit configuration.
Each review identifies its generated sources and checks unconnected sinks
at their individual fanouts. These are structural checks. Routed timing and
synchronizer MTBF remain separate physical obligations.

Both native simulators passed 59 DMA tests and 21 shared-cell tests each.
The [AXI Copy test](../../rtl/src/tests/memory/copy_memory.veryl) checks
a 19-byte transfer between different lanes. The test failed on the
previous byte-at-a-time segmentation. The [write replay test](../../rtl/src/tests/execution/unaligned_copy.veryl)
checks that a 128-byte row read in two beats survives a write fault and
reissues only its three-beat write. Independent span checks cover both
endpoint boundaries and the useful byte masks at all five port widths.

The [bandwidth matrix](../../docs/rtl/performance.md) covers 1, 2 and 8
channels at each of five memory widths. All 90 existing cycle measurements
match the previous design. The 15 additional 16 KiB copies start in source
lane 1 and the last destination lane. The monitor checks the data, actual
byte counts, physical beats and elapsed time through Fence.

All 15 profiles passed random Copy at seed 19. Each of the ten multichannel
profiles reached eight outstanding reads. The monitor observed 17–121 RLAST
overtakes, 16–203 switches between interleaved read IDs and 2–6 partially
delivered read IDs. Each reordered-write reset case observed two B overtakes.
Four additional builds exercise short and non-power-of-two burst limits.
Each passed random Copy, last-lane Copy, all four linear/SG combinations and
pattern Fill at seed 19.

| Channels | Register ports | Memory bits | Maximum beats per burst |
| ---: | ---: | ---: | ---: |
| 4 | 2 | 128 | 1 |
| 5 | 1 | 32 | 3 |
| 6 | 2 | 64 | 5 |
| 7 | 1 | 256 | 7 |

The simulation-only 8-channel 512-bit latency stress passed seven scenarios
at each of seeds 19 and 41. Both batch runs exercised extra synchronizer
latency on both pointers of every queue. The batches took 2,690 and 2,709
cycles. All nine checker mutations were rejected. These runs are separate
from the production coverage databases and the bandwidth comparison.

### Coverage with byte realignment

The seven campaigns retained all 2,547 previous test/seed pairs and added
61. All 2,608 passed. Each build rejected nine negative controls. The
monitor, software oracle, production RTL snapshot and native database were
checked together per build. The snapshot column gives the first twelve
hex digits of the hardware fingerprint.

| Register ports | Channels | Register / memory bits | Snapshot | Runs | Functional | Selected AXI VIP | Nonvacuous assertions | Reviewed code and port points |
| --- | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Direct, atomics off | 2 | 32 / 64 | `1e4b5a86342b` | 306 | 121/121 | 68/68 | 58/63 | 709 |
| Direct | 2 | 32 / 64 | `f158a6c4303b` | 290 | 125/125 | 80/80 | 58/63 | 615 |
| Work + Admin | 2 | 32 / 64 | `04d14c2fa936` | 291 | 125/125 | 108/108 | 69/78 | 658 |
| Work + Admin, AXI4 | 3 | 64 / 128 | `b7db87f826dd` | 353 | 138/138 | 96/96 | 81/90 | 882 |
| Direct | 8 | 32 / 64 | `316cf426907b` | 451 | 233/233 | 80/80 | 130/135 | 1,472 |
| Work + Admin | 8 | 32 / 64 | `5fd10eb2ee2b` | 451 | 233/233 | 108/108 | 141/150 | 1,478 |
| Work + Admin | 8 | 64 / 512 | `8d665996600d` | 466 | 233/233 | 110/110 | 141/150 | 1,463 |

All seven closed line, condition, branch, FSM and external port toggle
after [point-level review](coverage-holes.md). At 512 bits the direct
hits were 4,093/4,181 lines, 4,046/4,391 conditions, 1,708/1,793 branches,
1,005/1,838 FSM points and 3,770/3,882 port transitions. Internal toggle
remains diagnostic. The five direct or nine dual-port stall checks per
build retain their required witnesses. The new write size assertion fired
in every build. Each build passed its register credit, frontend, admission
and window ownership proofs.

The return-pressure test retains simultaneous release and adds a skewed
release of descriptor reads ahead of queued write responses. The live
reset test moves a global reset through outstanding writes. Every managed
build hits the execution mux's global stop condition. Independent proofs
exclude a stopped upstream offer at a sampling edge.

### Mapped timing and area with byte realignment

The timing runs use the seven RTL snapshots above, generated from PDMA
`a68d0c87` and [my-veryl-cells `a340e1f7`](https://github.com/shady831213/my-veryl-cells/commit/a340e1f7ad656c45232946d350ce074580e717ff).
The comparison with `030fc85d` holds the profile, target libraries, RAM
boundary, I/O delays and clocks fixed. The targets are 1 GHz for core
and memory and 500 MHz for each independent register clock.

All seven profiles passed the December 18 setup review. Four met the
targets in the standard run shown in the first setup column. The three
eight-channel profiles required extra optimization. Independent database
reloads reproduced the timing results, mapped cell identities, RAM inventory
and individual crossing slacks. Area is the sum of mapped logic cell areas
in µm², rounded after calculating the change. Crossing slack is the minimum
over paths with a 0.5 ns budget.

| Ports | Channels | Memory bits | Atomics | First setup (ps) | Core setup after optimization (ps) | Previous area | New area | Change | Crossing slack (ps) |
| --- | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Direct | 2 | 64 | Off | 0.0 | 0.0 | 42,276 | 43,267 | +2.34% | 197.5 |
| Direct | 2 | 64 | Both | 0.0 | 0.0 | 42,407 | 44,035 | +3.84% | 196.9 |
| Work + Admin | 2 | 64 | Both | 0.0 | 0.0 | 44,160 | 46,397 | +5.07% | 200.7 |
| Work + Admin | 3 | 128 | Off | 0.0 | 0.0 | 80,348 | 80,963 | +0.77% | 165.7 |
| Direct | 8 | 64 | Both | −21.2 | +0.5 | 97,840 | 99,224 | +1.41% | 196.8 |
| Work + Admin | 8 | 64 | Both | −10.6 | 0.0 | 98,892 | 99,413 | +0.53% | 198.7 |
| Work + Admin | 8 | 512 | Both | −36.5 | +0.1 | 281,731 | 281,006 | −0.26% | 156.0 |

Each eight-channel design underwent another `syn_opt` pass on its saved
database. This closed the 64-bit Work/Admin build. Direct reached −4.7 ps.
From that database a further nominal pass missed by 2.3 ps at 106 endpoints.
A separate pass starting at the same −4.7 ps checkpoint increased the
core setup uncertainty by 20 ps during optimization. Restoring the nominal
uncertainty before reporting and saving the database gave +0.5 ps on core
and 0 ps on memory. The exported timing constraints matched the original
ones, including each crossing's source and destination sets.

On 512-bit Work/Admin the first two nominal passes reduced the core setup
deficit to 23.2 ps and then 14.6 ps. The second pass increased the number
of violations from 2,478 to 4,278. After two more passes, all 20 worst
paths started at the three execution owner bits. They select the active
channel's Copy state and influence both the cursor update and the request
queues. [Restricting register duplication](../../impl/dma/README.md#eight-channel-512-bit-checkpoint)
to those bits and continuing optimization reduced the deficit from 7.9 ps
to 5.0 ps and then 3.4 ps. These passes leave the pipeline depth unchanged.

The 512-bit profile required seven extra passes. The last pass added 10 ps
of setup uncertainty during optimization.
After restoring the original constraints, a separate database reload
reproduced +0.1 ps on core, 0 ps on memory and +307 ps on both register
ports, with zero violating endpoints. All three eight-channel databases
reproduced the original timing constraints and crossing endpoint sets
with no path adjustments.

The 512-bit audit confirmed one 64-row × 4,096-bit Copy RAM boundary
and no ULVT cells. All 24 crossing checks met the 0.5 ns budget with
at least 156.0 ps of slack. The 16 local synchronizer stage checks
retained normal clock timing with a minimum slack of 820.6 ps.

The [RAM model](../../docs/rtl/memory-budget.md) accounts for pin load.
The estimates exclude physical SRAM area, power and intrinsic timing.
Routed timing and synchronizer MTBF still require physical qualification.

## Independent execution requests, 2026-12-15

The [directional admission test](../../rtl/src/tests/memory/directional.veryl)
fills a read tracker, advances a write, then reverses the pressure. It checks
the eventual receipts under the original tags. Both native simulators passed
57 tests. The seven [implementation configurations](../../docs/rtl/constraints.md)
each passed 11 focused VIP scenarios with seed 19 and rejected nine checker
mutations. These runs are separate from the full coverage campaigns.

All seven CDC and RDC reviews matched their own generated inputs. They
accounted for 280 CDC and 23,226 RDC findings across the seven runs, including
43 and 4,656 in the eight-channel 512-bit build. The writer now has its own
reconvergence review. Unconnected, unclocked sink dispositions were checked
against individual fanouts. These structural checks do not establish physical
timing or synchronizer MTBF.

For the previously failing 512-bit Copy case, seed 19 now passes the original
zero-additional-bubble test. At seed 41 the old and new designs have identical
batch completion time. See the [bandwidth measurements](../../docs/rtl/performance.md)
for per-width rates, comparison boundaries and remaining fixed costs.

The 15 bandwidth profiles passed 90 zero-delay runs, 15 random Copy runs
and 20 multichannel stress runs. At fixed seed 19 the ten multichannel Copy
runs each reached eight outstanding reads. The pin monitor observed 22–144
RLAST overtakes, 16–197 interleaved RID switches and two to five partial
RIDs per run. Each reordered-B reset run observed two B overtakes. Identical
tests on the shared-queue baseline provided 64 completed timing comparisons
with identical cycle counts and one reproducible failure. The 64 KiB test is
new and has no baseline timing.

In a separate simulation-only snapshot of the eight-channel 512-bit design,
the synchronizer latency stress passed seven scenarios at seeds 19 and 41,
including reset under a full writer, return pressure and cross-ID reordering.
All nine negative controls were rejected. The multichannel throughput test
recorded a deferred sample on **both pointers of all four queues** at each
seed. The batches took 2,713 and 2,715 cycles. These runs are excluded from
the ordinary zero-delay bandwidth table, production coverage and synthesis.

### Whole-core coverage with independent read and write requests

The [common plan](plans/dual-atomic.tsv), [disabled-atomic additions](plans/atomic-disabled-extra.tsv)
and [managed additions](plans/managed-extra.tsv) passed 2,547 simulations.
Each row has its own build, native database and proof inputs. The counts
sum per-configuration checks across builds. Exploratory seeds outside the
plans contribute no hits.

| Ports | Channels | Register / memory bits | AXI | Native atomics | Runs | Functional | Selected AXI VIP | Nonvacuous assertions | Reviewed code and port points |
| --- | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: | ---: |
| Direct | 2 | 32 / 64 | 5 | Disabled | 299 | 121/121 | 68/68 | 57/62 | 715 |
| Direct | 2 | 32 / 64 | 5 | 32, 64 | 283 | 125/125 | 80/80 | 57/62 | 632 |
| Work + Admin | 2 | 32 / 64 | 5 | 32, 64 | 284 | 125/125 | 108/108 | 68/77 | 676 |
| Work + Admin | 3 | 64 / 128 | 4 | Disabled | 346 | 138/138 | 96/96 | 80/89 | 890 |
| Direct | 8 | 32 / 64 | 5 | 32, 64 | 440 | 233/233 | 80/80 | 129/134 | 1,489 |
| Work + Admin | 8 | 32 / 64 | 5 | 32, 64 | 440 | 233/233 | 108/108 | 140/149 | 1,496 |
| Work + Admin | 8 | 64 / 512 | 5 | 32, 64 | 455 | 233/233 | 110/110 | 140/149 | 1,482 |

All seven reports closed line, branch, condition, FSM and external port
toggle after [individual review](coverage-holes.md). At 512 bits the direct
hits were 4,013/4,101 lines, 1,650/1,736 branches, 4,008/4,371 conditions,
1,005/1,838 FSM points and 3,770/3,882 port transitions. Internal toggle
remains diagnostic. All five additional assertions per configuration fired
nonvacuously. The existing five single-port or nine dual-port stall checks
retain their required witnesses.

The two-channel Work/Admin replay at seed 1 exercised simultaneous Copy RAM
read and write to different rows. On the 512-bit configuration, Fetch
failure coincided with successor publication on channels 3 and 7 at seeds
9 and 43 respectively. Global reset at seed 1 hit the remaining execution
condition. The three-channel reset hit it at seeds 19 and 41. The
[edge-level replay](coverage-holes.md#admission-and-outstanding-list-reads)
explains why this condition can hit without a stopped transfer.

### Mapped timing and area with independent requests

All seven builds met synthesized setup at 1 GHz for core and memory and
500 MHz for each register clock. The final worst slack was 0 ps on core
and memory and 307 ps on each register clock. All groups had zero violating
endpoints. The two eight-channel Work/Admin designs required a second
optimization of the same mapped design under unchanged constraints. The
64-bit build initially missed 1,693 endpoints on the core clock, with
the worst path from the Work address to a channel event consumer. At 512
bits, 938 core endpoints initially missed setup. The worst path started at
the Admin write enable and ended at a channel event consumer.

The area comparison uses the same compiler, resolved configuration, clock
targets and [RAM boundary](../../docs/rtl/memory-budget.md) for both designs.
The shared queue baseline includes the wide R and W pipeline registers.
Area is the mapped logic cell total, rounded after calculating the delta.
The last column gives the smallest slack over the 0.5 ns crossing budgets.

| Ports | Channels | Memory bits | Atomics | HDL digest prefix | First setup (ps) | Shared area | Split area | Delta | Crossing slack (ps) |
| --- | ---: | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |
| Direct | 2 | 64 | Off | `a86e18021cc9` | 0.0 | 41,346 | 42,276 | +2.25% | 195.3 |
| Direct | 2 | 64 | Both | `da212ce8786e` | 0.0 | 41,989 | 42,407 | +1.00% | 194.6 |
| Work + Admin | 2 | 64 | Both | `e96350ecbda7` | 0.0 | 43,066 | 44,160 | +2.54% | 194.5 |
| Work + Admin | 3 | 128 | Off | `a2b9c164ac96` | 0.0 | 78,570 | 80,348 | +2.26% | 159.6 |
| Direct | 8 | 64 | Both | `c5a91b9126a7` | 0.0 | 97,180 | 97,840 | +0.68% | 198.7 |
| Work + Admin | 8 | 64 | Both | `17578579124f` | −3.1 | 97,392 | 98,892 | +1.54% | 198.7 |
| Work + Admin | 8 | 512 | Both | `6afcb818b08f` | −2.0 | 283,612 | 281,731 | −0.66% | 148.5 |

Reopening each final database reproduced the clock setup verdict and
every reported crossing and synchronizer-stage slack. The minimum local
synchronizer-stage slack was 820.6 ps. Area includes the additional narrow
read FIFO and any remapping elsewhere. A smaller total on one build does
not imply that the FIFO is free. The estimates exclude physical SRAM area,
power and intrinsic timing. Routed timing and MTBF remain unqualified.

## Wide memory interface and 512-bit limit, 2026-12-14

The [managed eight-channel profile](../../rtl/profiles/managed-8ch-512.json)
combines two 64-bit register ports with 512-bit AXI5 memory and both atomic
widths. The limit applies to one memory beat. The default eight-beat burst
occupies 4,096 bits in each of the 64 Copy RAM rows. The [configuration tests](../../rtl/flow/tests/configuration_test.py)
check the derived geometry and invalid widths. The snapshot command
rejected a 1,024-bit port before creating a project.

This checkpoint includes both the R lookup and W output registers. The
native, focused VIP and static crossing results below include both changes.
The subsequent full campaign exposed the eight-channel, 512-bit write gap
at seed 19. The shared execution queue did not pass that scenario. All
seven builds met synthesized setup, with additional optimization on both
eight-channel Work/Admin builds. Their initial worst setup slacks were
−0.9 ps at 64 bits and −14.7 ps at 512 bits. Both finished at 0 ps under
the [control-budget RAM assumptions](../../docs/rtl/memory-budget.md).
The earlier coverage and timing tables below describe the R-only change.

Both native Veryl backends passed 56 tests. The
[wide return test](../../rtl/src/tests/memory/read_profile.veryl) interleaves
two IDs, wraps from byte lane 56 to lane 0, and holds the receipt consumer
stopped through consecutive RLASTs. The earlier reader stalled on the second
RLAST. The updated reader accepted both, reused a tracker, accepted a peer
atomic R through the bypass and held a third ordinary return under backpressure.
Each of the three expected tags and payloads arrived exactly once. A separate
[malformed response test](../../rtl/src/tests/memory/wide_read_errors.veryl)
kept two same-ID reads in flight. It injected an unsolicited nonterminal R
on another ID, checked the first real payload and required an early RLAST
error on the second owner alone.

The [wide write test](../../rtl/src/tests/memory/wide_write.veryl) let both
addresses go ahead of W. It held the final narrow beat for three cycles,
checked data and strobes across the lane wrap and verified that B credit
stayed closed until the actual WLAST handshake. The next full-width beat
followed immediately. Both completions retained the correct tags when
the responses arrived in reverse order.

The focused VIP runs used seed 19. Each profile passed short and long Copy,
multi-channel Copy, fetch pressure, reset with reordered B, register roles,
atomic word and atomic return error tests. The atomic-disabled profile checks
the disabled behavior. All five rows have zero read and write gaps in the
zero-delay 16 KiB aligned Copy. Each direction transferred one beat per cycle.

| Ports | Channels | Register bits | Memory bits | AXI | Beats per direction | Descriptor AR to Fence B (cycles) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Direct | 2 | 32 | 32 | 5 | 4,096 | 4,181 |
| Work + Admin | 8 | 32 | 64 | 5 | 2,048 | 2,113 |
| Work + Admin | 3 | 64 | 128 | 4 | 1,024 | 1,091 |
| Direct | 2 | 32 | 256 | 5 | 512 | 579 |
| Work + Admin | 8 | 64 | 512 | 5 | 256 | 325 |

See the [matched latency comparison](../../docs/rtl/performance.md) for the
cost of registering the RID lookup result on 128-, 256- and 512-bit ports
and the W output on the 512-bit port.
The 32- and 256-bit profiles have focused simulation coverage only.

The six configurations in the December 11 register-port matrix and the new
eight-channel wide configuration each passed eight register tests across
seeds 19 and 41. All nine checker mutations on each build were rejected with
the expected diagnostics.

### Whole-core coverage before adding the W register

With the R lookup change alone, the [base plan](plans/dual-atomic.tsv),
[atomic-disabled additions](plans/atomic-disabled-extra.tsv)
and the [512-bit column](plans/managed-extra.tsv) account for 2,536 passing
runs. Each row used its own snapshot, testbench, proof results and coverage
database. Bin counts are per configuration.

| Ports | Channels | Register / memory bits | AXI | Native atomics | Passing runs | Functional bins | Selected AXI VIP bins | Reviewed code and port waivers |
| --- | ---: | ---: | ---: | --- | ---: | ---: | ---: | ---: |
| Direct | 2 | 32 / 64 | 5 | Disabled | 298 | 121/121 | 68/68 | 714 |
| Direct | 2 | 32 / 64 | 5 | 32, 64 | 282 | 125/125 | 80/80 | 631 |
| Work + Admin | 2 | 32 / 64 | 5 | 32, 64 | 282 | 125/125 | 108/108 | 675 |
| Work + Admin | 3 | 64 / 128 | 4 | Disabled | 345 | 138/138 | 96/96 | 890 |
| Direct | 8 | 32 / 64 | 5 | 32, 64 | 439 | 233/233 | 80/80 | 1,488 |
| Work + Admin | 8 | 32 / 64 | 5 | 32, 64 | 439 | 233/233 | 108/108 | 1,495 |
| Work + Admin | 8 | 64 / 512 | 5 | 32, 64 | 451 | 233/233 | 110/110 | 1,481 |

Every profile closed line, branch, condition, FSM and external port-toggle
coverage after [point review](coverage-holes.md). Internal toggle remains
diagnostic. For example, the 512-bit build hit 3,905/3,993 lines, 1,609/1,695
branches, 3,958/4,320 conditions, 1,005/1,838 FSM points and 3,770/3,882
port toggles directly. The remaining 1,481 points have reviewed dispositions.

At 512 bits a 64-byte Copy fits in one beat. The [error test](tests/dut/recovery/fatal.svh)
now sizes the transfer in beats so that a successful final beat follows
the injected first-beat error on multi-beat profiles. The [length sweep](tests/dut/copy/linear.svh)
exercises every full-width burst length from one to eight, including the
previously missed six-beat write. Nine additional Fetch failure seeds raised
17 condition points from zero to hit across all eight channels in the final
451-run merge. No Fetch failure exclusion was needed for this build.

### Crossing checks

Each policy was checked against a new elaboration. The table reports the
native finding counts before applying the exact reviewed dispositions.
All fourteen reviewed checks had zero unresolved findings.

| Configuration | CDC | RDC |
| --- | ---: | ---: |
| [Direct 2, atomics off](../../impl/dma/reviews/direct-default-2ch.tcl) | 33 | 1,962 |
| [Direct 2](../../impl/dma/reviews/direct-ports-2ch.tcl) | 33 | 2,382 |
| [Direct 8](../../impl/dma/reviews/direct-ports-8ch.tcl) | 33 | 4,494 |
| [Work + Admin 2](../../impl/dma/reviews/split-ports-2ch.tcl) | 40 | 2,388 |
| [Work + Admin 8](../../impl/dma/reviews/split-ports-8ch.tcl) | 40 | 4,500 |
| [Work + Admin 3, AXI4 128, atomics off](../../impl/dma/reviews/split-wide-3ch.tcl) | 40 | 2,151 |
| [Work + Admin 8, AXI5 512](../../impl/dma/reviews/split-8ch-512.tcl) | 40 | 4,539 |

On the three-channel build, the new read slice's bus-domain valid bit
accounts for 12 additional reset paths. On the new eight-channel build,
the read and write slice valid bits and the Admin mailbox's wide-access
indication each contribute 13 paths relative to the 64-bit baseline.
Every grouped destination was reported as unconnected with no destination
clock. Flattened fanout checks
found no sequential endpoints on any referenced bit, including all 4,282
distinct bits checked for the 512-bit configuration. These structural checks
do not establish the mapped delay or physical synchronizer margin.

### Timing comparison before adding the W register

The core and memory AXI clocks run at 1 GHz and each register port at
500 MHz. Slack is in ps. The first-pass column gives the minimum setup slack
across clock groups after standard synthesis. The remaining columns describe
the independently reopened candidate. Area excludes the Copy SRAM.

| Ports | Channels | Register / memory bits | Atomic widths | Hardware fingerprint | First pass | Register | Core | Memory AXI | Logic cell area (µm²) |
| --- | ---: | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |
| Direct | 2 | 32 / 64 | Disabled | `183634f2c0c7` | 0.0 | 307.0 | 0.0 | 0.0 | 41,366 |
| Direct | 2 | 32 / 64 | 32, 64 | `ae8c24706032` | 0.0 | 307.0 | 0.0 | 0.0 | 41,994 |
| Work + Admin | 2 | 32 / 64 | 32, 64 | `e51048d0e683` | 0.0 | 307.0 each | 0.0 | 0.0 | 42,977 |
| Work + Admin | 3 | 64 / 128 | Disabled | `d31a36f95cbc` | 0.0 | 307.0 each | 0.0 | 0.0 | 78,581 |
| Direct | 8 | 32 / 64 | 32, 64 | `a7f02017aa14` | 0.0 | 307.0 | 0.0 | 0.0 | 96,915 |
| Work + Admin | 8 | 32 / 64 | 32, 64 | `6aaaa3b23384` | −12.2 | 307.0 each | 0.0 | 0.0 | 97,735 |

The three-channel AXI4 return path previously had −40.9 ps memory-clock
slack and 9,161 failing endpoints. Capturing the RID lookup result before
burst assembly removed those violations in the standard run.

The eight-channel 64-bit managed build bypasses the lookup slice. Its
first pass missed core setup at 4,891 endpoints, with the worst path
from `admin_work_write_enable` to channel 5's command producer. Reopening
the database reproduced the miss. One more `syn_opt` pass on that database
under unchanged constraints cleared all violations. The second database
also passed the RAM and mapped crossing audits.

The 512-bit comparison used the same eight-channel managed profile and
identical clock constraints. Both original runs timed out during reporting
after saving the optimized databases. Independent reopens reproduced these
diagnostic results. Neither configuration met the setup target.

| 512-bit AXI5 pipeline | Fingerprint | Core WNS (ps) | Bus WNS (ps) | Bus endpoints failing setup |
| --- | --- | ---: | ---: | ---: |
| Original | `a81a415b0531` | −8.1 | −247.6 | 37,381 |
| Registered R lookup | `a90b6a635444` | −13.2 | −164.4 | 576 |

The first build's critical path runs from RID to partial burst storage.
The second build's violations end at all 512 WDATA outputs, 63 WSTRB
outputs and BREADY. The WDATA paths combine beat selection with byte
alignment before the external output delay. A separate BID lookup feeds
BREADY. The [writer](../../rtl/src/dma/memory/axi/write.veryl) now registers
the assembled W beat on the 512-bit interface.

## Managed Admin writes to channel work registers, 2026-12-11

The [access contract](../../model/modeling/docs/function-isolation.md) allows
firmware to inspect a channel and optionally write its work registers. The Work
port remains available throughout. In the managed model, firmware ran Copy and
Fence with the Host window closed and retained its write permission across
channel and DMA reset. The full-feature Rust workspace passed 633 tests.

Both native Veryl backends passed 53 tests each. The split-port tests exercise
concurrent writes to separate channels, Work priority for same-channel writes,
pre-write readback, and the absence of ACK and Resume side effects on a rejected
write. Changing permission between AXI address and data checks when access is
authorized. Changing it while B is stalled checks that the captured response is
stable.

The AXI VIP register queue, role, strobe and decode tests passed at seeds 19
and 41 on each of the following profiles. All nine checker mutations were
rejected on each profile. Mapped writes with permission disabled returned
`SLVERR`, including a zero-strobe write. Aligned holes returned `DECERR`.

| Ports | Channels | Register width | Memory interface | Native atomic widths | Passing runs |
| --- | ---: | ---: | --- | --- | ---: |
| Direct | 2 | 32 | 64-bit AXI5 | 32, 64 | 8 |
| Work + Admin | 2 | 32 | 64-bit AXI5 | 32, 64 | 8 |
| Direct | 8 | 32 | 64-bit AXI5 | 32, 64 | 8 |
| Work + Admin | 8 | 32 | 64-bit AXI5 | 32, 64 | 8 |
| Direct | 2 | 32 | 64-bit AXI5 | Disabled | 8 |
| Work + Admin | 3 | 64 | 128-bit AXI4 | Disabled | 8 |

In independent SV runs at two and eight channels, Admin ran Copy/Fence with
the Work clock stopped. Channel reset waited for a withheld AXI write response.
After firmware permission was disabled and the Work clock started, Work ran a
fresh Copy/Fence. The two-channel direct build passed the same data and reset
checks through its single port.

The standalone Copy/Fence and reset-drain test passed with native atomics
disabled at every channel count from one through eight on both topologies.
The first managed two-channel compiler invocation timed out before simulation.
A fresh invocation compiled the same snapshot and passed the DUT checks.

Static crossing checks used the 32-bit register and 64-bit AXI5 profiles with
both atomic widths enabled. Each source-bound policy matched the CDC and RDC
reports for its elaboration. All eight checks finished with zero unresolved
findings.

| Ports | Channels | Reviewed CDC | Reviewed RDC | Review policy |
| --- | ---: | ---: | ---: | --- |
| Direct | 2 | 33 | 2,382 | [Direct 2](../../impl/dma/reviews/direct-ports-2ch.tcl) |
| Direct | 8 | 33 | 4,494 | [Direct 8](../../impl/dma/reviews/direct-ports-8ch.tcl) |
| Work + Admin | 2 | 40 | 2,388 | [Managed 2](../../impl/dma/reviews/split-ports-2ch.tcl) |
| Work + Admin | 8 | 40 | 4,500 | [Managed 8](../../impl/dma/reviews/split-ports-8ch.tcl) |

Two atomic-disabled profiles also passed both checks with zero unresolved
findings. The two-channel direct AXI5 build had 33 CDC and 1,962 RDC findings.
The three-channel managed build with 64-bit registers and 128-bit AXI4 memory
had 40 CDC and 2,140 RDC findings. Its policy accounts for the wider register
payloads and channel tags at their elaborated endpoints. See the
[direct profile](../../impl/dma/reviews/direct-default-2ch.tcl) and
[wide profile](../../impl/dma/reviews/split-wide-3ch.tcl).

### Whole-core coverage

The whole-DMA regression uses the [dual-atomic test and seed plan](plans/dual-atomic.tsv).
The directed register checks additionally compare Admin diagnostic reads with
Work reads on every channel, check write-only actions and exercise write
contention. Both 2- and 8-channel managed configurations toggled every Admin
RDATA bit in both directions through the frontdoor. The earlier high-bit
exclusions applied to the management-only read path.

| Ports | Channels | Native atomic widths | Passing runs | Functional bins | Selected AXI VIP bins | Reviewed code and port waivers |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| Direct | 2 | 32, 64 | 281 | 125/125 | 80/80 | 632 |
| Work + Admin | 2 | 32, 64 | 281 | 125/125 | 108/108 | 676 |
| Direct | 8 | 32, 64 | 438 | 233/233 | 80/80 | 1,489 |
| Work + Admin | 8 | 32, 64 | 438 | 233/233 | 108/108 | 1,496 |
| Direct | 2 | Disabled | 297 | 121/121 | 68/68 | 714 |
| Work + Admin | 3 | Disabled | 343 | 138/138 | 96/96 | 883 |

Each listed row passed the native code and external port-toggle review with
zero open points, the per-instance functional checks, the AXI VIP gate and
all nine checker mutations. The review also checked the snapshot-bound
admission, burst-window ownership and register credit proofs. Internal toggle
is diagnostic.

The two atomic-disabled builds ran the two-channel scenario matrix and the
[supplemental seeds](plans/atomic-disabled-extra.tsv). The baseline direct
merge missed a Copy stall with a stale cache entry. Window replay exercised
it on the unchanged executable. The initial three-channel merge missed six
specific row transitions across five burst rows. The expanded campaign hit
all six, including a buffered successful read, read retry and cancellation.
Both builds observed overlapping read bursts, cross-ID read completions,
same-ID Fetch occupancy and a peer B response during reset.

### Mapped timing for the Admin write-enable change

Core and memory AXI clocks have a 1 ns period. Each AXI-Lite register clock
has a 2 ns period. The table reports worst setup slack in ps after mapping
and logic optimization. A split port has two register clocks.

| Ports | Channels | Register / memory bits | AXI | Atomic widths | Hardware fingerprint | Register | Core | Memory AXI |
| --- | ---: | --- | --- | --- | --- | ---: | ---: | ---: |
| Direct | 2 | 32 / 64 | 5 | Disabled | `bf3a5a7e2d2c` | 307.0 | 0.0 | 0.0 |
| Direct | 2 | 32 / 64 | 5 | 32, 64 | `56acacad529b` | 307.0 | 0.0 | 0.0 |
| Work + Admin | 2 | 32 / 64 | 5 | 32, 64 | `aafa212a75f9` | 307.0 each | 0.0 | 0.0 |
| Work + Admin | 3 | 64 / 128 | 4 | Disabled | `b5e174d20f18` | 307.0 each | 0.0 | **−40.9** |
| Direct | 8 | 32 / 64 | 5 | 32, 64 | `97071f928cea` | 307.0 | 0.0 | 0.0 |
| Work + Admin | 8 | 32 / 64 | 5 | 32, 64 | `1e23accfcc8a` | 307.0 each | **−2.0** | 0.0 |

In the eight-channel managed build, 665 core endpoints missed setup with
−610.5 ps total negative slack. The worst path runs from the Work mailbox's
core-side address register to channel 5's command-ring producer. The twenty
reported paths also include the Admin work-write-enable input to an event-ring
consumer and the execution owner to segment state. An independent reopen of
the eight-channel database reproduced the −2.0 ps core violation. A second
`syn_opt` on this mapped database, with the same constraints, produced a
candidate with 0.0 ps core and bus WNS, 307.0 ps on each register clock and
zero violating endpoints. Its independent database audit also verified the
64 × 512-bit Copy RAM and all fourteen synchronizer chains and seven
bundled-data paths. The table records the standard single-pass result.

The three-channel AXI4 build missed setup in the memory AXI domain, with
9,161 violating endpoints and −328,923.6 ps total negative slack. Its worst
paths start at `memory_rid`. In the [AXI read
endpoint](../../rtl/src/dma/memory/axi/read.veryl), the ID selects the oldest
tracker, which determines the beat alignment and position in the 1,024-bit
burst. The critical paths end in the partial-burst or completed-receipt
data registers. A separate reopen of the mapped database reproduced −40.9 ps
and the 24 × 1,024-bit Copy RAM geometry. The mapped crossing budgets passed
on this build. An additional logic optimization on the saved netlist, using
the same clocks and constraints, improved bus slack to −28.4 ps. Reopening
that candidate showed 9,000 endpoints still violating setup, including the
same ID-to-receipt path.

All four passing profiles reproduced their setup results and Copy RAM
geometry after a database reopen. The mapped crossing checks passed on all
six profiles with ten synchronizer chains and five bundled-data paths per
direct build, and fourteen chains and seven paths per managed build.

The control-budget RAM model includes pin load. Physical SRAM timing, area
and power and post-route setup and hold require separate qualification.

## Direct and managed DMA register ports, 2026-12-11

Four 32-bit register / 64-bit AXI5 memory builds enable both atomic widths.
The hardware fingerprints below identify the emitted HDL and configuration.
The two-port builds have independent Work and Admin AXI-Lite clocks. The
single-port builds retain the original direct pins.

| Ports | Channels | Hardware fingerprint | Reviewed CDC | Reviewed RDC |
| --- | ---: | --- | ---: | ---: |
| Direct | 2 | `629ed45d876ee62290554aba295aad35b3ab78326dc0c45ab1043993c94c86aa` | 33 | 2,382 |
| Direct | 8 | `e8c5721ca76b7664b1cda58681dd7398195d5db4e6bd57ea5ec17f1ccdbdaece` | 33 | 4,494 |
| Work + Admin | 2 | `8b9d876abf2fd7069cee3d16e3e4e0ece1a8782d9056ad0e4da3da2283225ff2` | 40 | 2,388 |
| Work + Admin | 8 | `8aba6e1181da786f504eadb0088adffe0bf9f334b3c28693f46d5e472702df88` | 40 | 4,500 |

All eight static gates have zero unresolved findings. The additional
port introduces a second mailbox and another set of resetless AXI slice
payload registers qualified by resettable valid bits. Each policy identifies
its actual synchronized endpoints and core convergence point. Historical
replay requires the policies from this checkpoint's revision.

Both native simulation backends passed 53 tests. The register-owner test
commits an admin reset and a work access on the same core edge and checks
which channel changed. The AXI test holds one port's response while the
other completes a request. Independent SV smoke runs also completed a
Copy/Fence after draining a reset with B withheld, using both physical
topologies. Per-port formal checks proved the frontend credit invariants
and the response mailbox's reserved credit, and witnessed successive
transfers on each elaborated port.

All four hardware fingerprints also passed the admission and burst-window
ownership proofs. The 64-bit register / AXI4 memory build at three channels
passed the split-port queue, aperture, strobe and address-alias cases at two
seeds and rejected all nine checker mutations. In the 32-bit register
configurations, the zero-delay 16 KiB Copy transferred 2,048 beats in 2,048
bus cycles in each direction at both channel counts and with either register
topology.

The standalone Copy/Fence and reset-drain smoke passed for each channel count
from one through eight, with both register topologies and native atomics disabled.
Two direct-profile compiler launches timed out at startup. Fresh invocations
against the same snapshots completed compilation and passed the simulation.

The [whole-DMA regression plan](plans/dual-atomic.tsv) passed on both
topologies. The table counts distinct test/seed pairs for each executable.
Each build also rejected all nine checker mutations.

| Ports | Channels | Passing runs | Functional bins | Selected AXI VIP bins | Reviewed code and port waivers |
| --- | ---: | ---: | ---: | ---: | ---: |
| Direct | 2 | 281 | 125/125 | 80/80 | 619 |
| Work + Admin | 2 | 281 | 125/125 | 108/108 | 740 |
| Direct | 8 | 438 | 233/233 | 80/80 | 1,452 |
| Work + Admin | 8 | 438 | 233/233 | 108/108 | 1,570 |

Each profile has zero open line, branch, condition, FSM or external port
toggle points after the [point-by-point review](coverage-holes.md). Internal
toggle remains diagnostic. The extra 28 managed VIP bins are measured on
the Admin interface independently of Work. At two channels, replay seeds
73 and 149 respectively exercise a deferred Copy write and simultaneous
buffer access to different rows on the split topology.

### Implementation estimates

All four control-budget builds met the 1 ns core/bus and 2 ns register-clock
targets after mapping and logic optimization. Core and bus setup slack was
0.0 ps in each build. Every register clock had 307 ps slack.

| Channels | Register ports | Cell area (µm²) | Vectorless power (mW) |
| ---: | --- | ---: | ---: |
| 2 | Direct | 42,132.972 | 78.812 |
| 2 | Work + Admin | 41,796.993 | 78.980 |
| 8 | Direct | 97,746.518 | 160.460 |
| 8 | Work + Admin | 96,835.424 | 160.599 |

The whole-core estimates use the same constraints and include changes in
mapping across the design. The RAM model accounts for pin loading. Physical
SRAM area, power and intrinsic timing, and post-route timing, remain unqualified.
Each profile passed an independent mapped-database reopen and RAM audit.
The mapped crossing checks verified ten synchronizer chains and five payload
paths per direct build, and fourteen chains and seven payload paths per split build.

## Native Veryl integration top, 2026-12-09

The default project builds `pdma_rtl_DmaConfigured` directly. The AXI4
and AXI5 tops expose the same ports apart from AXI5 AWATOP, and both retain
the `dma` instance. Elaborated SV comparisons against the preceding checkpoint
matched all 129 instance paths at two channels and all 153 at eight, including
port widths and parameter values. Rebuilding the eight-channel profile in a
second directory reproduced the same hardware fingerprint.

Genus elaboration, clock and crossing constraints, and RAM inventory passed
at two and eight channels. Fresh CDC/RDC checks used the existing endpoint
rules and closed with 33 CDC findings per profile and 2,382 / 4,494 RDC
findings respectively. Area, power and mapped timing refer to the earlier
mapped snapshots.

Some generic type names and generated SV line numbers changed when the top
started supplying named Veryl constants. The compiler source maps identified
the corresponding Veryl source locations for all 298 / 527 reviewed unhit
line, branch and condition bins. The coverage table records the coordinates
for both layouts and retains the same instance, outcome and rationale.

| Channels | UVM scenario/seed passes | Functional bins hit | Required AXI VIP bins hit | Native Veryl tests (CC / Cranelift) |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 269/269 | 125/125 | 80/80 | 51/51 on each |
| 8 | 428/428 | 233/233 | 80/80 | 51/51 on each |

Both profiles closed line, branch, condition, FSM and external port toggle
after the existing dispositions. Each passed four formal proofs, rejected
all nine checker mutations and passed all 20 negative tests of the coverage
review. The historical two- and eight-channel reports also passed with their
original coordinates. A separate three-channel AXI4 profile with a 64-bit
register bus and 128-bit memory bus passed multichannel Copy, reset with
reordered B responses and Fetch pressure.

## Unpatched upstream compiler, 2026-12-09

The dual-atomic configurations use upstream Veryl `6e3ab8ad` with an empty
patch manifest. On both profiles the emitted HDL and package resources match
the preceding registered-cell checkpoint. The compiled simulation executable
and each formal proof carry the new snapshot identity. Pairing an older
executable with that snapshot fails the coverage review on both profiles.

| Channels | UVM scenario/seed passes | Checker mutations rejected | Functional bins hit | Required AXI VIP bins hit | Formal waiver proofs |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 269 | 9/9 | 125/125 | 80/80 | 4/4 |
| 8 | 428 | 9/9 | 233/233 | 80/80 | 4/4 |

Line, branch, condition, FSM and external port toggle each had zero open
points using the existing waiver table. Each profile also passed all 20
negative checks of the coverage review itself.

The CDC and RDC reviews were rerun against the new design manifests with
the same endpoint rules. CDC reviewed 33 findings per profile. RDC reviewed
2,382 at 2 channels and 4,494 at 8 channels, with zero unresolved on either.
Mapped area and timing remain measurements of their original snapshots.

## Registered cell packages, 2026-12-09

The 2- and 8-channel coverage campaigns used the registered
`my_common_cell` 0.4.0 and `my_generic_tech_cell` 0.2.0 packages. Each
reused seed 19 runs from its own compiled testbench and ran the remaining
scenario/seed pairs from the dual-atomic plan against that same executable.
The coverage review checks the full testbench manifest and binds each native
database to the executable and the generated hardware.

| Channels | Scenario/seed passes | Checker mutations rejected | Functional bins hit | Required AXI VIP bins hit | Formal waiver proofs |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 269 | 9/9 | 125/125 | 80/80 | 4/4 |
| 8 | 428 | 9/9 | 233/233 | 80/80 | 4/4 |

Line, branch, condition, FSM and external port toggle all had zero open
points after review. Internal toggle remains a diagnostic. The raw eight-channel
report missed the second failed descriptor read after Fetch started discarding
on each channel. The [Fetch window test](../../rtl/src/tests/execution/fetch_window.veryl)
drives both successful and failed trailing replies and checks that taking the
original failed head leaves the window empty. A mutation that published a
second head failed this check. These 16 instance points are recorded as
waivers with component evidence in the [review table](coverage/points.tsv).

The [atomic collector test](../../rtl/src/tests/memory/atomic_receipt_credit.veryl)
now presents a second B with the same tag and a conflicting error status
while the first result awaits downstream credit. The first result survived
all four stalled cycles. Removing the duplicate-B guard made the test fail.
Both native Veryl backends passed all 51 tests on each configuration.

## Verification directory review, 2026-12-07

Against the DMA RTL at `d6f03766`, freshly compiled 2- and 8-channel
testbenches each passed all 135 DUT scenarios and five testbench selftests at
seed 19. Each rejected all nine checker mutations. Moving the command builders
and AXI read witness preserved all 195 declarations compared across the two
SystemVerilog packages.

The reorganized coverage tools reproduced the DMA and AXI qualification
results from both full campaigns below. Each relocated waiver reference was
checked against its original scenario. A separate nine-run native database
sample exercised flat and hierarchical merge equivalence, report generation
and hole extraction through the new entries.

## DMA core naming and hierarchy, 2026-12-07

The configured top still instantiates one DMA core. Its datapath instance now
owns the channel fetchers and shared execution engine under `dma.datapath`.
The RAM inventory, passive probes, formal queries and coverage dispositions
follow the renamed hierarchy. See the [current instance tree](../../docs/rtl/microarchitecture.md#12-实际实例树与源码).

Compared with the December 4 dual-atomic snapshots, every emitted module,
interface and package matched token for token after accounting for the
declared identifier changes and ignoring whitespace and comments. The
comparison covered 211 declarations at 2 channels and 226 at 8. Both native
Veryl backends passed all 51 tests. The static reviews matched 37 CDC findings
per profile and 2,386 / 4,498 RDC findings respectively, with zero unresolved.
Synthesis preparation resolved the single physical RAM binding in each profile.
The [December 4 acceptance](#dma-core-acceptance-2026-12-04) remains the
reference for mapped area and timing.

The 2- and 8-channel regressions passed all 269 and 428 scenario/seed
combinations and rejected all nine checker mutations per profile. The fresh
databases reproduced the December 4 raw code counts and assertion results.
All 125 and 233 functional bins were hit, respectively. Each profile hit all
80 required AXI VIP bins and passed the same four formal waiver proofs.
Line, condition, branch, FSM and external port toggle each had zero open
points after review.

## DMA core acceptance, 2026-12-04

Source `ecf071e883ee0fe1f5ec62815ba7efdecce6c6f9`. Both profiles started with
empty output directories. Each used a new Veryl snapshot, simulation executable,
native coverage database, four waiver proofs, static runs and a full synthesis.
All 56 emitted HDL files per profile matched the preceding baseline in content
and compilation order. The CC and Cranelift simulation backends each passed all 51 native Veryl tests.

| Channels | Scenario/seed passes | Checker mutations rejected | Functional bins | Required AXI VIP bins | Reviewed CDC / RDC | Final setup WNS, core / bus / registers |
| ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 2 | 269 | 9/9 | 125/125 | 80/80 | 37 / 2,386 | 0 / 0 / 307 ps |
| 8 | 428 | 9/9 | 233/233 | 80/80 | 37 / 4,498 | 0 / 0 / 307 ps |

The fresh native databases reproduced the previous raw code-coverage counts,
reviewed point dispositions, functional instance counts and assertion results.
Line, condition, branch, FSM and external port toggle had zero open points
after review. Internal toggle remains diagnostic. All four pin-level concurrency
checks and all sixteen atomic return checks passed per profile. The same five
nominal stall antecedents per profile retain their separate proof evidence.

The zero-delay 16 KiB linear Copy took 2,048 bus cycles for 2,048 beats in each
direction, with zero payload bubbles and 2,113 cycles from descriptor to Fence.
The two-span SG case took 2,512 cycles from descriptor to Fence. Both spans
sustained one beat per cycle, with 157 idle cycles in each direction at the
single span boundary.

Both mapped designs met setup at 1 GHz core and bus and 500 MHz registers.
Each mapped database passed a separate reopen and RAM audit. Logic areas were
42,219.639 and 97,792.967 library units. Both matched the preceding estimates
under identical libraries and constraints. The control-budget RAM accounts
for boundary loading. Physical SRAM area and intrinsic timing, routed timing
and MTBF require separate qualification.

The [maintainability review](../../docs/rtl/organization-review.md#dma-core-maintainability-after-acceptance-2026-12-04)
records the remaining ownership and reuse findings against the same source.

### Replaying the measured scenarios

[Indexed test and seed matrix](plans/dual-atomic.tsv).
Override `channels`, `atomic32=1` and `atomic64=1` on the default profile.
Use the [snapshot and simulation entries](README.md) and the
[implementation launchers](../../impl/dma/README.md). Select the matching
`copy-atomic64-2.tcl` or `copy-atomic64-8.tcl` static review.
The following serial replay uses the same simulator arguments as the parallel
campaign. The full map used a `PDMA_SYNTH_TIMEOUT` of 28,800 seconds and the static runs used
a `PDMA_STATIC_TIMEOUT` of 2,400 seconds. Set `channels` to 2 or 8 and `out` to an absolute output directory
containing that profile's fresh `snapshot` and `build`. Run from the repository root.

```bash
set -euo pipefail
export PDMA_RUN_TIMEOUT=${PDMA_RUN_TIMEOUT:-600}
export PDMA_COVERAGE_TIMEOUT=${PDMA_COVERAGE_TIMEOUT:-2400}
flow=verification/dma/flow
mkdir "$out/full"
awk -F '\t' -v n="$channels" 'NR > 1 {
    count = split($(n == 2 ? 2 : 3), seeds, ",")
    for (i = 1; i <= count; i++) print $1, seeds[i]
}' verification/dma/plans/dual-atomic.tsv > "$out/full/plan.txt"
printf 'suite=dut\nclock_mode=random\n' > "$out/full/configuration.txt"
while read -r test seed; do
    args=(+clock_mode=random)
    case "$test" in
        pdma_multichannel_copy_test|pdma_reset_reordered_b_test|pdma_fetch_pressure_test)
            args+=(+PDMA_AXI_ACTIVITY) ;;
        pdma_atomic_word_test|pdma_atomic_return_error_test|pdma_atomic_split_status_test)
            args+=(+PDMA_AXI_ATOMIC) ;;
        pdma_sg_throughput_test)
            args+=(+PDMA_SG_SPAN_BUDGET=157) ;;
    esac
    bash "$flow/run.sh" "$out/build" "$out/full/$test/seed-$seed" "$test" "$seed" "${args[@]}" </dev/null
    printf 'PASS test=%s seed=%s\n' "$test" "$seed" >> "$out/full/results.txt"
done < "$out/full/plan.txt"
PDMA_TESTS=pdma_aligned_copy_test bash "$flow/regression.sh" "$out/build" "$out/controls" 19
bash "$flow/coverage.sh" "$out/build" "$out/full" "$out/report"
```

Use the four [proof runners and closure checks](README.md) with these outputs.
Pass `--controls "$out/controls" --plan "$out/full/plan.txt"` to the DMA review.
The AXI review consumes the same `report`.

## AMBA VIP protocol subset

### Expanded request and return coverage

The two full profiles used the same RTL snapshots and scenario/seed pairs as
the initial checkpoint. Both enabled Atomic32 and Atomic64. The memory VIP
selected channel 0's engine ID (1) for its same-ID counters. The pin probe
separately observed four outstanding Fetch reads of ID 0 in each profile's
multichannel Copy at seed 19.

| Channels | Passing runs | Register requirements | Memory requirements | Concurrency pin checks | Atomic return checks |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 269 | 28/28 | 52/52 | 4/4 | 16/16 |
| 8 | 428 | 28/28 | 52/52 | 4/4 | 16/16 |

Both full reports cover ordinary successful INCR bursts of lengths 1 through
8 in each direction and all twelve port/direction/response combinations.
The native interleaving diagnostic remained 0/4 in both. At seed 19 the
eight-channel Copy saw three partially delivered RIDs, 82 RID switches after
nonterminal beats and 92 RLAST overtakes. The earlier two-channel merge,
when evaluated against the expanded gate, failed the same-AWID requirement
and lacked the new Fetch and atomic pin evidence.

On both full profiles the seven PDMA functional groups and their required
instances retained closure. Comparison with the previous merges found no
changed line, condition, branch, FSM or toggle bits across the DMA and reviewed
port instances. Internal toggle remains informational. The existing reviewed
dispositions for the other metrics still leave zero open points.

The three-channel profile with 64-bit registers, 128-bit memory and both
atomic widths passed 60 scenario/seed pairs. Its native report had 81 of
82 required observations. A successful ordinary six-beat INCR read remained
uncovered. The same executable ran four additional seeds each of random Copy
and mixed linear/SG Copy. The combined 68 runs reached **28/28 register and
54/54 memory requirements**, all four concurrency pin checks and all 16
atomic return checks. A separate native report for `pdma_random_copy_test`,
seed 251, attributes 12 samples to that six-beat read. The expanded wide
population also hit three of the four diagnostic native interleaving bins.

A separate two-channel, 32-bit memory profile with only Atomic64 enabled
ran the word, return-error and split-status scenarios at seed 19. All seven
applicable native atomic request shapes and nine atomic return requirements
passed. The Swap error returned SLVERR on both R beats and on B. The split
case returned two OKAY R beats and a SLVERR B. Removing the final R beat,
marking the first one last, or changing the error BID in a copy of the
captured trace each caused rejection. This profile was qualified for the
atomic checks only.

### Initial 40-bin checkpoint

The previous two- and eight-channel full regressions each hit 38 of the 40
selected port-specific VIP bins. Both misses were alternating AXI4-Lite write
strobes. The updated register test issues both patterns, checks `SLVERR` for
each, and reads the command base back after each access to confirm that both
halves retain their original value. The same test exercises `0x5/0xa` on a
32-bit port and `0x55/0xaa` on a 64-bit port.

On the same 269 and 428 scenario/seed pairs, both full regressions reached
**22/22 register bins and 18/18 memory bins**. All three required pin checks
passed on each profile. The existing seven PDMA functional groups and the
instance-specific code and assertion review passed again. A comparison of the
native per-instance vectors found identical line, branch, condition, FSM and
toggle hits to the preceding full regressions. All three simulation builds
described here used testbench manifest
`51a39d9238d338d3e3114b5390ae253bb555bfe7dfacb8ff272056f785df138d`.

The three-channel profile with 64-bit registers and 128-bit memory also hit
22/22 register bins and 18/18 memory bins in 33 passes across 14 scenarios.
The first 18 passes left the maximum RVALID-to-RREADY delay unhit. Including
the window reset and replay workloads exercised that delay on the same build.
This is a supplemental protocol check for the wider ports.

The independent memory-pin probe measured the following at seed 19. The first
four measurements are from multichannel Copy. The final column is from a
separate scenario that holds an old write response across channel reset and
checks its peer can complete a Fence before that response returns.

| Channels | Peak outstanding reads | Cross-ID RLAST overtakes | RID switches after nonterminal beats | Peak partially delivered RIDs | Cross-ID B overtakes during the reset scenario |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 8 | 29 | 14 | 2 | 2 |
| 8 | 8 | 92 | 82 | 3 | 2 |

The native interleaving-depth group remained **0/4** on all three profiles.
In the two full reports, the separate timing diagnostics for intervals between transactions reached
16/27 read and 29/45 write bins on AXI4-Lite, and 27/27 and 45/45 on the
memory port. The report lists each missing interval. [Protocol coverage criteria](axi-coverage.md)

### VIP sampling audit

An instrumented replay of the eight-channel Copy scenario at seed 19 observed
the existing memory VIP callback and reproduced the wire counts in the table.
The first four read bursts completed with RID 0. The native depth counter
at their ends was 0, −1, −2 and −3. Subsequent bursts of the same RID can
subtract at their last beat without adding at their first beat. Across
3,065 read-beat callbacks the observer recorded 960 wakeups of the shared
read/write interleave event.
The read flag was set at every wakeup and the counter ranged from −2,378
to −2. The replay's native report again had zero hits in bins 1 through 4.
For this VIP version the reported depth cannot qualify interleaving. Preserve
the raw result and use the independent R-handshake witness.

The native same-ID outstanding groups have a separate configuration dependency.
Two eight-channel return-pressure runs used the same RTL, scenario and seed
19, changing only the VIP's coverage ID selector between runs. Both passed
with eight outstanding writes on the pins. Selecting the default ID 0 gave
zero hits at same-AWID depth 8. Selecting channel 0's engine ID 1 gave three
hits at depth 8. This identifies the missing observation as a monitor
selection issue. These diagnostic builds are separate from the full regression
databases.

An AtomicSwap error replay checked the native atomic R-response cross against
the pins. After accepting the Swap at ID 15, the DUT received a B handshake
with SLVERR and an RLAST handshake with SLVERR at that ID. The scenario passed.
The same run's VIP cross reported Swap × SLVERR for B but Swap × OKAY for R.
In the inspected monitor the read response value used by this coverpoint is
updated in the ordinary/coherent read path; the atomic crosses are sampled
in write processing. Use the issued atomic operation and its actual R/B
handshakes for return-status qualification.

## Whole-DMA regression and reviewed holes

All 135 DUT scenarios ran on each dual-width Atomic profile. The 269 and 428
passing scenario/seed pairs include every pair from the 200- and 360-run
baselines. Direct comparison of the native per-instance vectors found zero
lost hits in line, condition, branch, FSM and toggle. The DMA gained 67 and
101 raw condition hits, respectively. The eight-channel database also gained
one condition in the request-crossing checker. The RTL report excludes that
checker from DUT coverage.

| Channels | Runs | Raw line | Raw condition | Raw branch | Raw FSM | Raw external toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 269 | 2,107/2,149 | 2,010/2,225 | 822/864 | 261/470 | 1,220/1,336 |
| 8 | 428 | 3,487/3,565 | 3,549/3,905 | 1,477/1,554 | 1,005/1,838 | 1,280/1,388 |

Both profiles passed the reviewed coverage gate with **zero open points** for
line, condition, branch, FSM and external port toggle. Each waiver below
identifies the physical instance and missing outcome. Internal toggle retains
its raw count and is outside the closure target.

| Channels | Line waivers | Condition waivers | Branch waivers | FSM waivers | External toggle waivers | Raw internal toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 42 | 215 | 42 | 209 | 116 | 92,711/133,386 |
| 8 | 78 | 356 | 77 | 833 | 108 | 162,067/273,636 |

The [individual points](coverage/points.tsv) refer to 92 shared
[rationales and evidence sources](coverage/reasons.json). For example, the
833 eight-channel FSM waivers comprise 704 burst-row transitions excluded by
the issue and receipt rules, 128 same-edge reuse transitions demonstrated at
the component port, and one maintenance result available only at admission.
[FSM analysis](fsm-holes.md#reset-during-live-traffic)

All seven functional covergroups reached their goals. The reports contain
125/125 and 233/233 group bins, with 151/151 and 481/481 bins in the separately reported instances.
The two profiles had nonvacuous successes for 52/57 and 124/129 assertions,
respectively, with zero failures. Five nominal stall antecedents on each
profile have separate credit or ownership evidence. On each closed report the
[review selftest](coverage/report/dma_review_selftest.py) rejected all seven damaged inputs,
including a substituted seed, a lost functional cross and a stale waiver.

### Reset at the return boundary

The [payload fault scenario](tests/dut/channel/reset.svh) injects a read PageFault
on each physical channel. It issues channel reset at nine offsets relative
to the observed AXI read response. It checks the old destination and Fence
marker, then runs a fresh Copy to completion on the same channel. The
[SG scenario](tests/dut/copy/sg_reset_receipt.svh) places reset at fifteen offsets
around the release of the first span's write response. The accepted span
must have the expected bytes, the following Fence must stay clear, and a
fresh SG command must finish. Both scenarios run through the register
interface and observe the DMA's memory accesses.

Both scenarios also passed at seeds 19 and 41 on four supplemental profiles.
These exercise a single channel with one row and one write credit, 32-bit
memory with Atomic64, 128-bit memory with both atomic widths, and 64-bit
memory with atomics disabled. Each of the six builds rejected all nine
checker mutations with their expected diagnostics. All six used testbench
manifest `0d29113e909b2def05a1ab2dcef058115ca26aefb2409be3f7af47618205de6f`.

The [Veryl window test](../../rtl/src/tests/execution/window_cancel.veryl)
isolates a different boundary. After a successful read with write credit
withheld, it cancels during the RAM load or while the write offer is held.
It then reuses the same slot with different data. The only accepted write
must contain the replacement data. All 51 Veryl tests passed on both the
CC and Cranelift backends.

### Evidence for unreachable conditions

The register frontend, command-admission and Copy-window proofs ran against
the emitted RTL from each qualified snapshot. The first number below counts
queries that ruled out a violation. The second counts satisfiable checks of
the invariant, such as a held B response overlapping an active read. The
frontdoor scenarios supply the corresponding execution evidence.

| Proof | 2 channels (ruled out / satisfiable) | 8 channels (ruled out / satisfiable) |
| --- | ---: | ---: |
| [AXI-Lite request and response ownership](coverage/register_frontend.py) | 2 / 2 | 2 / 2 |
| [Command, grant and SG ownership](coverage/admission.py) | 46 / 4 | 178 / 4 |
| [Copy window and burst-row ownership](coverage/window_ownership.py) | 59 / 2 | 221 / 2 |

A separate [register mailbox proof](coverage/register_credit.py) retained both
clocks. On both snapshots it excluded a response stall and reached a second
transfer after the first credit returned. The [point review](coverage-holes.md)
records the nominal synchronizer and reset assumptions.

### SG throughput

For the 16 KiB, two-span SG test, the last R beat of the first span and first R
beat of the next span were 158 bus clocks apart. From the last payload R to the
last B of the old span took 20 clocks, then 15 to the first metadata AR. Eight
metadata reads took 103 clocks from first to last AR. Both independent lists
contained one skipped empty entry followed by a live entry, each requiring two
64-bit reads. The final AR to the new payload R took 20 clocks. This accounts
for all 157 idle R cycles. W had the same total gap. Both spans sustained one
beat per clock internally. The checker also verifies which entries were read
during the transition. At the measured clock ratios and zero responder delay,
`+PDMA_SG_SPAN_BUDGET=157` passed and a separate run with 156 failed at
`SG_SPAN_LATENCY`. [SG scenario](tests/dut/copy/sg_throughput.svh)

The one-channel, 32-bit configuration with one burst row and one write credit
did **not** meet the continuous-payload throughput check. The same 16 KiB SG
Copy reached its Fence with the expected data. Each direction transferred
4,096 beats in 20,677 bus clocks, including 16,581 idle clocks (0.7924 bytes
per clock). With one row the next burst cannot reuse storage before the current
write retires. This configuration has functional coverage; the continuous
payload performance result above applies to the measured eight-row profiles.

## Directed handshake, Fetch and scatter-gather checks

The two- and eight-channel Atomic32/64 profiles each passed ten scenarios at
seeds 19 and 41. Each build rejected all nine checker mutations with their
expected diagnostics. Both used testbench manifest
`f746f80c8cc1d2c1780722eacf5c04243c0c25650b9650a1bfa07c0f47371584`.
The directed cases check every channel's masked Trap and scoped Abort, rejected
MMIO writes during global reset, and independent source/destination start/end
overflow. The Fetch pressure scenario prepublishes a Copy and Fence on each
channel, crosses a page during descriptor fetch, and checks every destination
with the memory clock running at 1/128 of the register clock frequency.

At zero responder delay on eight channels, a 16 KiB SG Copy transferred 2,048
beats in each direction. The 157 idle cycles on each path occurred at the single
8 KiB span boundary. Both spans sustained one beat per clock. The monitor also
checked the list bytes read for both walks, the descriptor start count and the
destination at Fence. Descriptor start to Fence took 2,512 bus cycles at both
seeds. The 157-cycle observation is specific to this list and clock profile.
[SG scenario](tests/dut/copy/sg_throughput.svh)

The original stalled-handshake assertions remain enabled. Additional checks
observe register request credit in the nominal synchronizer configuration,
reserved register response capacity, acceptance at the register bank and
retirement of tagged core receipts. The AXI4-Lite wrapper now ties its optional
request IDs low and checks both response IDs while valid. These directed results
carry no coverage waivers. [DUT checks](tb/dut.sv)

## Event publication and Fetch coverage

All 99 DUT scenarios ran on both the two- and eight-channel Atomic32/64
profiles. Each profile replayed every scenario/seed pair in the
[previous whole-DMA regression](#live-reset-response-ownership-and-address-decoding).
Eight channels also ran the full list at seed 41 and the command-ring geometry
scenario at every seed from 1 through 64. The latter contributed 62 additional
pairs. All six configurations used testbench manifest
`9e8b0cfbfa61ed27a89fd3e6226df30b4281a8d27ed5ad939fb1618ff487c51c`.

| Channels | Distinct passing runs in the merge | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 190 | 2,107/2,149 | 1,920/2,225 | 820/864 | 261/470 | 91,579/133,386 | 1,220/1,336 |
| 8 | 356 | 3,487/3,565 | 3,354/3,905 | 1,477/1,554 | 1,005/1,838 | 159,395/273,636 | 1,280/1,388 |

The final native databases retain the original simulation identities for
all 190 and 356 positive runs. A per-instance comparison against the previous
175 and 286 inputs matched the shape checksums and found every previously
hit line, condition, branch, FSM and toggle point still covered in the DMA
subtree and its two external bus interfaces. On eight channels the added
stimulus hit 46 more condition points, the AXI-Lite read-address hold branch
and 3,849 more internal toggle directions. The [Fetch address trace](coverage-holes.md#a-fetch-address-transition-hidden-by-a-changed-allocation)
explains why comparing only totals would have missed two lost transitions in
the initial replay.

All seven declared functional groups reached their goals. URG reported
1,612 actual Fetch reservations on two channels and 8,810 on eight channels.
For each physical channel the reservation cover count matched the range
assertion's real successes, with zero failures. The [assertion review](coverage-holes.md#assertion-witnesses)
identifies which other antecedents were exercised only at a component boundary.

Four additional configurations each passed 25 focused scenarios at seeds 19
and 41. They cover single-channel 32-bit memory with one burst row, two-channel
32-bit memory with Atomic64, three channels with 128-bit memory and 64-bit
registers, and five channels with single-beat bursts. All six configurations
rejected the nine checker mutations. Ten testbench selftest runs passed
separately. The [event scenarios](#event-write-ordering-and-recovery) include
final-write failure after the first fragment was already stored.

At zero delay both main configurations transferred the 16 KiB aligned Copy
in 2,048 read cycles and 2,048 write cycles, one beat every cycle in each
direction. Fill took 2,048 write cycles. Descriptor-to-Fence latency was
2,113 cycles for Copy and 2,094 for Fill. The immutable design manifests
match the earlier [mapped synthesis](#mapped-synthesis-with-both-atomic-widths-enabled)
and [CDC/RDC reviews](#native-axi5-atomic64-and-semaphore). Those implementation
results retain their original qualification date and physical SRAM limits.

## Event write ordering and recovery

The [event scenarios](tests/dut/recovery/event.svh) place a 24-byte event across a 4 KiB
boundary and hold each write response in the memory VIP. While B is pending,
frontdoor reads check the event producer and the event-non-empty cause; the
successor Fence must remain untouched. An ordinary stopping error can already
be visible during that interval.

| Interleaving | Observed outcome |
| --- | --- |
| Release the final successful B | Software consumes exactly one event with the original task ID, error code and progress. The adjacent slot retains its sentinel. |
| Fail the final B after the preceding fragment succeeded | The first page contains the task ID. The channel reports EventWrite, the producer and non-empty cause stay zero, software cannot pop an event and the successor Fence stays untouched. The same channel completes a fresh Copy/Fence after reset. |
| Request channel or DMA reset with final B held | Reset reads busy while B is held. After B returns, reset completes with an empty event ring. Fresh Copy/Fence succeeds. |
| A peer descriptor fetch raises device fatal with final B held | Checked both orders. Returning B before requesting reset leaves the old event unpublished. Requesting reset first leaves it busy until B returns. Both orders recover through DMA reset. |
| Cancel before the write is accepted | At the [engine port](../../rtl/src/tests/execution/event_publication.veryl), channel reset and a fatal protocol receipt were each applied before the offer and during a stalled offer. Reopening ready at that boundary issued no write, advanced no producer and raised no spurious channel fatal. |

Testbench manifest `08147985acfe885850cdc15918a55283f4e91fdb22ea2032f47c37413896e7e8`
passed seven DUT scenarios at seeds 19 and 41 on each of the 1-, 2- and
8-channel profiles (42 runs). The single-channel profile used 32-bit memory;
the other two used 64-bit memory and exercised the independent peer fatal.
All three profiles rejected the nine existing checker mutations. In a separate
two-channel experiment, moving producer advancement from successful final
receipt to final request acceptance caused the event-boundary test to reject
the early publication while B was held. The engine-port test passed on the CC
and Cranelift backends.

The subsequent tail-error scenario targets the last byte's AXI transaction,
allowing each configuration to choose its own burst split. A separate RTL
mutation removed the successful-response requirement from producer advancement.
The ordinary two-channel testbench rejected it at seed 19 with `TASK_EVENT`
when the failed write published an entry. The engine-port suite also drove
full and invalid geometry inputs at preparation and during a stalled offer.
It observed the corresponding fatal code and no accepted write in all four
cases. The full native suite, including the eight-owner scoped Abort check,
passed all 47 tests on each of CC and Cranelift.

## Directed closure of whole-DMA coverage holes

On the same RTL as the live-reset checkpoint, the focused regression exercised
five event-ring geometry errors, a zero-valued Resume write after repair, and
overlapping AXI-Lite read/write transactions. Its testbench manifest is
`3357e72117a497d0431ebbf38999509784dac5023adf3d33333f95376ad8b148`.

| Channels | Register / memory bits | Positive scenario/seed runs | Geometry trials | Fetch assertion real successes / failures |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 32 / 64 | 12 | 20 | 76 / 0 |
| 3 | 64 / 128 | 12 | 30 | 112 / 0 |
| 8 | 32 / 64 | 12 | 80 | 292 / 0 |

The six DUT scenarios ran at seeds 19 and 41. Each configuration rejected all
nine checker mutations; only positive runs entered its merge. For the
eight-channel inputs, a single flat merge and a bounded two-level merge produced
identical dashboard metrics and retained all 12 source runs. The
[hole analysis](coverage-holes.md) distinguishes reachable cases, integration
invariants and observation-point differences.

## Live reset, response ownership and address decoding

The regression used RTL source `4979abb6` and testbench manifest
`f7b1e64139b74ae5524bbdacc602ef6c7c4554650d5cb85bc6095c551e056119`.
The two- and eight-channel RTL manifests match the mapped Atomic32/64
checkpoint below. For each configuration, the previous scenario/seed list was
replayed on the **same executable** used for the expanded list. Earlier
binaries, testbench selftests and expected failures were excluded from both
coverage merges.

| Channels and sample | Positive runs | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2, previous list replayed | 133 | 2,101/2,149 | 1,893/2,225 | 816/864 | 244/470 | 87,576/133,386 | 946/1,336 |
| 2, expanded | 175 | 2,107/2,149 | 1,909/2,225 | 819/864 | 261/470 | 90,336/133,386 | 1,220/1,336 |
| 8, previous list replayed | 246 | 3,481/3,565 | 3,286/3,905 | 1,473/1,554 | 940/1,838 | 152,502/273,636 | 1,062/1,388 |
| 8, expanded | 286 | 3,487/3,565 | 3,308/3,905 | 1,476/1,554 | 1,005/1,838 | 155,546/273,636 | 1,280/1,388 |

Every previously covered named FSM transition was retained. The two expanded
profiles reached the goals of all seven declared functional coverage groups.
The address scenarios exercise both transition directions on the memory
address bus. The remaining eight-channel port holes include fixed AXI
attributes and encodings outside the selected burst and atomic operations.
The [per-owner analysis](fsm-holes.md#reset-during-live-traffic) accounts for
all 209 and 833 missing raw FSM transitions.
The [whole-DMA hole analysis](coverage-holes.md) also accounts for the
eight-channel line and branch misses and gives an independent MMIO witness
for 24 previously uncovered event-ring condition bins.

All 95 DUT scenarios ran on two and eight channels. The expanded lists retain
the earlier reset/replay stress seeds, run the new scenarios at seeds 19 and
41, and also run active power cycle, mixed Copy errors, Timestamp wrap and
late SG receipt at seeds 3, 11, 73 and 127. Four additional configurations
ran 14 directed scenarios at seeds 19 and 41:

| Channels | Register / memory bits | Burst beats / slots per channel | Read / write outstanding | Native atomic widths |
| ---: | ---: | ---: | ---: | --- |
| 1 | 32 / 32 | 8 / 1 | 8 / 1 | Disabled |
| 2 | 32 / 32 | 8 / 8 | 8 / 8 | 64 |
| 3 | 64 / 128 | 8 / 8 | 8 / 8 | 32, 64 |
| 5 | 32 / 64 | 1 / 3 | 3 / 2 | 32 |

The six configurations passed 573 distinct DUT configuration/scenario/seed
combinations. All nine existing checker mutations were rejected on each
configuration. Five testbench selftests passed at both seeds. Four separate
single-change RTL mutants were rejected by the unchanged two-channel
testbench at seeds 19 and 41:

| Injected change | Software- or platform-visible failure |
| --- | --- |
| Stop extending the confirmed prefix after a read PageFault freezes the Copy window | The stopping-error event underreports `bytes_completed`. |
| Resample the platform timer on Timestamp Resume | The stored timestamp belongs to the post-wrap epoch. |
| Use the returning SG word as the selected channel’s scratch data | The peer reads address `0x10` outside its permitted payload. |
| Clear the selected channel’s SG debt on a foreign return | The old owner’s channel reset stays busy. |

The [reset and SG analysis](fsm-holes.md#reset-during-live-traffic) includes
the cold-reset stimulus correction and the distinction between validation
and execution walks. The [requirements table](requirements.md) maps the
scenarios to the hardware/software observations.

## Dual-width AXI5 verification closure

The two- and eight-channel regressions used the final Atomic32/64 RTL
manifests listed below and testbench manifest
`949bd9187437cb997f4da7b6198dbbf7d219a16bf3e1ae570210e74cf111d1bf`.
Each merge contains only distinct passing simulations from its own executable.

| Channels | Positive runs | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 133 | 2,101/2,149 | 1,893/2,225 | 816/864 | 244/470 | 87,518/133,386 | 936/1,336 |
| 8 | 246 | 3,481/3,565 | 3,286/3,905 | 1,473/1,554 | 940/1,838 | 152,408/273,636 | 1,056/1,388 |

Both profiles ran all 83 scenarios at seed 19, the two new cases at seed 41,
and reset, replay, W-first fault and Fill stress at seeds 3, 11, 23, 37, 53,
67, 79, 103, 127, 157, 193 and 257. Eight channels also ran the rest of the
suite at seed 41 and window reset at seeds 277 through 308. Both profiles
rejected all nine checker mutations. Five two-channel testbench selftests
passed separately. A single-channel, single-row, single-write-outstanding
32-bit memory profile passed the two new scenarios at seeds 19 and 41.

All seven declared PDMA functional coverage groups reached their goals on
both profiles. Each physical channel hit all 23 declared command phase
transitions, including the Semaphore load-to-update edge. These bins are
sampled separately from compiler-extracted state machines.

The three newly covered maintenance transitions return from terminal results
to Idle on cold reset. The Fill scenario checks that a successful outstanding
write survives another burst's PageFault and Resume. Two separate DUT
mutations at both seeds confirmed the corresponding checkers.
The [FSM analysis](fsm-holes.md#quiescent-cold-restart-and-retained-fill-writes)
accounts for every remaining extracted transition.

On the isolated zero-delay 16 KiB scenario, each profile transferred
2,048 Copy read beats and 2,048 write beats in 2,048 bus cycles per direction.
Fill likewise took 2,048 write cycles. Descriptor-to-Fence latency was 2,113
cycles for Copy and 2,094 for Fill. The RTL, mapped timing constraints and
CDC/RDC review identities match the [mapped synthesis checkpoint](#mapped-synthesis-with-both-atomic-widths-enabled).

## Native AXI5 Atomic64 and Semaphore

The 64-bit capability uses the same physical channel and execution owner as
Atomic32. Two-channel UVM scenarios at seeds 19 and 41 checked 32- and
64-bit descriptors on 32-, 64- and 128-bit memory ports. The 32-bit port
enabled only Atomic64, so the same test also checked a stopping Unsupported
event for its disabled width. Successful cases required both the Fence and
the expected target bytes. The Semaphore repair test checked the unchanged
word while parked and replaced it before resume.

The native endpoint test checks both halves of a Compare address, W lanes
and byte enables, response backpressure, early and late RLAST, conflicting
R/B status and an unrelated read ID between two old-value beats. The
command-level test requests channel reset between R and B in both orders.
A contended 64-bit Semaphore test changes only the upper 32 bits after the
initial load and checks the fresh load and a single successful decrement.

Both native simulator backends passed 45/45 tests. MMIO discovery matched
each of the four combinations of the two capability bits. With both widths
enabled, the final two-channel and eight-channel designs passed their
directed suites at seeds 19 and 41. The two-channel 16 KiB aligned Copy
transferred 2,048 beats in 2,048 bus cycles in each direction at zero delay.

| Channels | Final design manifest SHA-256 | Reviewed CDC | Reviewed RDC |
| --- | --- | ---: | ---: |
| 2 | `d25cd1e0cd8159398772990f37d8849d0c235761596dcb4fa140952ffbd1c362` | 37 | 2,386 |
| 8 | `c2fabad20b1a458ed623141b1a719996958404016c63716bd35e94f2f6a30565` | 37 | 4,498 |

The whole-DMA coverage run used the two-channel dual-width build with design
manifest `596c3a607576d33a6b2afdae159e5c9bd8886c6f53db6f7b99863193ed1577d4`.
Seed 19 passed all 81 scenarios and rejected all nine checker mutations.
It covered 2,101/2,149 lines, 1,891/2,225 conditions, 816/864 branches,
213/470 FSM transitions and 86,961/133,386 internal toggles. The external
port total was 932/1,336. The checked Semaphore overflow bin was hit for
both channels. Adding 48 disjoint row-stress runs from the same executable
gave 2,101/2,149 lines, 1,893/2,225 conditions, 816/864 branches, 241/470
FSM transitions and 87,361/133,386 internal toggles. The
[per-machine comparison](fsm-holes.md#dual-width-native-atomics) accounts for
the remaining FSM holes. The final manifests above also include the additional
component-level high-word contention test.

Both reviews finished with zero unresolved findings. For the RDC
unconnected-sink group, each of the 695 referenced bits had zero downstream
sequential fanout in the respective flattened design. The exact
[two-channel](../../impl/dma/reviews/dual-atomic-2ch.tcl) and
[eight-channel](../../impl/dma/reviews/dual-atomic-8ch.tcl) policies bind to
those designs.

### Mapped synthesis with both atomic widths enabled

The same two manifests met final synthesized setup at 1 GHz on core and
bus and 500 MHz on the register interface. Each clock had zero TNS and zero
violating endpoints. The mapped-cell library checks and all ten mapped CDC
path budgets passed on both designs.

| Channels | Core WNS (ps) | Bus WNS (ps) | Register WNS (ps) | Logic cell area | Vectorless power (mW) |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 0 | 0 | +307 | 42,219.639 | 78.0095 |
| 8 | 0 | 0 | +307 | 97,792.967 | 161.063 |

The clock constraints, memory boundary loads, mapped library contents and
optimization settings matched the Atomic32-only baseline at each channel
count. The control-budget flow excludes physical payload SRAM area, power
and intrinsic timing. Post-route timing remains open.

## Optional two-channel AXI5 Atomic32 and Semaphore

The enabled two-channel design manifest is
`61b0bfe4d6bf042b299428908c421845fb87299cd86213f25e714b0d09ebb876`.
The disabled control is
`5c4c36613f8031f7cd93b97521c4fb566d0cfa3bc184e0a1bdff99be82d745e7`.
Both use the 64-bit memory bus. The public entry point for the enabled profile
is a configuration override of `{"atomic32": 1}`.

Both Veryl simulator backends passed all 44 tests. Directed transaction tests
check CompareExchange hit and miss, reset after either first response, no
channel clear before the second response and reuse after reset. The endpoint
test also exercises 32-, 64- and 128-bit buses, an old-value R before W,
a peer read, contradictory R/B status and a missing RLAST. The word-engine
test checks the arithmetic and logical results, Semaphore CAS loss and retry,
zero Wait yielding and Signal overflow.

The three-clock UVM test submits descriptors on both channels, then checks
target memory after a Fence or consumes the stopping error event and resets
the channel before releasing its buffers. Seeds 19 and 41 passed on both
profiles. On the enabled profile, the zero-delay 16 KiB Copy at seed 19
transferred 2,048 read beats and 2,048 write beats in 2,048 bus cycles per
direction, with zero bubbles.

Seed 19 passed all 80 scenarios in the first enabled-profile suite and rejected
all nine checker mutations. The whole-DMA counts were 2,080/2,126 lines,
1,829/2,148 conditions, 802/848 branches, 213/470 FSM transitions and
86,026/132,826 internal toggles. External-port toggles were 932/1,336.
Both channels hit the checked Semaphore overflow event bin. The [row-by-row
comparison](fsm-holes.md#two-channel-atomic32-comparison) separates
single-seed misses from architectural restrictions. Adding 48 targeted runs
to that same executable gave 2,080/2,126 lines, 1,831/2,148 conditions,
802/848 branches, 241/470 FSM transitions, 86,428/132,826 internal toggles
and 932/1,336 external-port toggles. The merged inputs were 128 distinct
test/seed pairs. No coverage exclusions were added.

A subsequent independent test injects a write-side PageFault into the
Semaphore CAS. It checks the old word while parked, changes the word during
repair, resumes the channel and checks the new count after its Fence. Both
seeds passed with Atomic32 enabled. The disabled profile returned Unsupported
and released software buffers only after channel reset. These additional
runs use a new testbench build and are separate from the coverage merge.

On the eight-channel Atomic32 snapshot
`1bdbae6cdfd818d7d0be4e24f592533f80da2d3cdf2cceac3c986cad2e37a541`,
seeds 19 and 41 passed each of the word-operation, Semaphore repair, peer
reset and peer parking scenarios. Its [eight-channel static
review](../../impl/dma/reviews/copy-atomic32-8.tcl) resolved all 37 CDC and
4,144 RDC findings. The latter includes 4,116 paths to disconnected endpoints
with zero sequential fanout on all 692 referenced bits. The throughput
measurement above applies to the two-channel profile.

The [two-channel Atomic32 review](../../impl/dma/reviews/copy-atomic32-2.tcl)
matches 37 CDC and 2,205 RDC findings on the enabled snapshot. The RDC result
includes 2,177 paths terminating at disconnected endpoints. A flattened
connectivity query checked all 692 referenced endpoint bits. Both reviewed
unresolved counts are zero. Physical SRAM and routed timing remain separate
qualification steps.

### Matched two-channel synthesis

Both snapshots used the same 12 nm library contents, clock and CDC constraints,
memory model and optimization settings. Final synthesized setup met 1 GHz on
core and bus (0 ps WNS, zero violating endpoints on each) and 500 MHz on the
register clock (+307 ps). Both runs passed the ten mapped crossing budgets,
the memory inventory and the mapped-cell library checks.

| Atomic32 | Logic cell area | Vectorless power (mW) |
| --- | ---: | ---: |
| Disabled | 41,923.400 | 78.3106 |
| Enabled | 42,510.828 | 80.0459 |

Enabling the feature added 1.40% logic cell area and 2.22% estimated power
over the same source with it disabled. Compared with the [previous two-channel
design](#register-and-copy-timing), the disabled configuration changed by
−0.09% in area and −0.34% in estimated power. The control-budget comparison
excludes physical payload SRAM, wiring and post-route timing.

The eight-channel Atomic32 snapshot identified above also met setup. Core
and bus WNS were 0 ps and register WNS was +307 ps, with zero TNS and zero
violating endpoints in each domain. All ten mapped CDC budgets passed. Logic
cell area was 99,569.111 and vectorless power was 166.309 mW under the same
control-budget assumptions. This run qualifies the Atomic32-only design.

## Register admission and Copy address progression

The two- and eight-channel design manifests are
`c321921b5bd1c51be10b00c4b83dc8b09aa2d0ccfd95d9421501c9b83db3fdae` and
`5e6deb213b6870da2a4203e2a0c0990f38f90ef6dc5acfaedb3aa86563ecb351`.
Both Veryl simulation backends passed all 40 checked-in tests. A held MMIO
reset request was accepted exactly once after cold-reset release with the
response backpressured. A separate CopyWindow check crossed 4 GiB at the
source and a different 4 KiB boundary at the destination. It checked each
request address against cumulative accepted bytes and checked the write data.
A 128-bit memory profile also advanced over three full 4 KiB bursts of 256
beats and a final 16-byte transfer.

The ring write limits scenario runs on every physical channel. With fetch
disabled, it publishes four valid descriptors, then tries to shrink the ring
to two entries, advance its producer past full, or move the producer back.
It also tries to consume an empty event ring. After enable, it checks that
both rings accept idempotent base and capacity writes and reject changes.
Each rejection is checked through the bus response and register readback.
A fresh Copy/Fence checks that the channel remains usable.

At seeds 19 and 41 the unmodified DUT rejected the shrink and retained a
capacity of four. Removing the occupancy check from an isolated two-channel
DUT let the previous geometry scenario pass. At both seeds the new scenario
received a successful bus response and read back two with four commands
outstanding. Both capacities were valid powers of two.

The before/after merges use testbench manifest
`8240ac0c61574e6b8853399a79c4f22603cb2816fd488a7069ffdeb0f92af514`.
Each baseline includes the previous 78 scenarios at seeds 19 and 41 and
the same row stress seeds as the register-strobe checkpoint. The second
merge adds the ring write limits case at both seeds. Both profiles rejected
all nine checker mutations. Seven register, Copy, replay and Fill scenarios
also passed at both seeds on the one-channel 32-bit memory/two-beat profile,
two-channel 32-bit memory/three-beat profile and three-channel 128-bit memory profile.
The ring write limits case also passed on the two-channel 64-bit register bus.
At four, five, six and seven channels, each profile passed the ring write
limits, reset with a reordered write response, and Wait/Drain scenarios at
both seeds. Together these runs exercise ring admission on every supported
channel count from one through eight.

| Channels | Positive simulations | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 204 → 206 | 2,009 → 2,015 / 2,058 | 1,654 → 1,669 / 1,939 | 759 → 762 / 807 | 241 / 470 | 85,934 → 86,144 / 129,282 | 929 / 1,336 |
| 8 | 236 → 238 | 3,364 → 3,394 / 3,474 | 2,993 → 3,056 / 3,619 | 1,404 → 1,419 / 1,497 | 937 / 1,838 | 148,316 → 149,524 / 269,528 | 1,036 / 1,388 |

All command and event ring register instances reached 38/40 lines and
19/21 branches. The two unexecuted assignments in each instance belong to
the opposite static producer role. A command ring lets software write
`producer` and hardware advance `consumer`. An event ring reverses those
roles. The native coverage counts retain both alternatives in each instance.
Two other unhit lines per channel mark an overflowing descriptor fetch as
failed. The register bank rejects enable if the entire command ring does
not fit in the address space and locks its base and capacity after enable.
The fetch index is masked to the admitted capacity, so legal MMIO cannot
produce that overflow. The command geometry scenario checks the rejection
at the software boundary.
Every channel hit all 22 checked command transitions. The maintenance
operation/result cross remained 6/6. Each burst row hit 14 of 28 extracted
transitions; all 28 remain in the denominator. The [FSM hole analysis](fsm-holes.md) accounts for all missing row and maintenance transitions.

The source-bound reviews resolved 37 CDC findings on each profile and 1,966
and 3,737 RDC findings at two and eight channels respectively. Registering
cold-reset release at the bank removed the previous reset-to-data findings on
the fetch/admission path. No new waiver classes were added. Each of the 689
unconnected sink bits per profile was checked against flattened connectivity.
Both profiles rejected all six review mutations, including a missing endpoint,
a stale design identity, and an incorrect grouped-sink count.

An independent eight-channel simulation varied each synchronizer's latency by
zero or one destination cycle. Global-reset MMIO, register byte strobes, ring
write limits, channel reset with a reordered write response, and backpressured
context maintenance all passed at seeds 7, 41 and 73.
Those 15 runs used a simulation-only synchronizer and are excluded from the
production coverage and timing figures.

At seed 19, each profile completed a 16 KiB aligned Copy in 2,113 cycles from
descriptor to Fence, and a 16 KiB Fill in 2,094 cycles. Each payload stream
transferred 2,048 beats in 2,048 bus cycles (Copy read and write, Fill write).

### Register and Copy timing

The synthesis comparison uses the same library contents, constraints, RAM
budget and optimization settings as the [Wait and maintenance
checkpoint](#wait-and-maintenance-timing). The table reports final core setup
at 1 GHz. Logic area and vectorless power exclude the physical payload SRAM.

| Channels | Core WNS (ps) | Core TNS (ps) | Violating endpoints | Logic cell area | Vectorless power (mW) |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 0.0 | 0.0 | 0 | 41,961.406 | 78.5791 |
| 8 | 0.0 | 0.0 | 0 | 97,503.142 | 160.633 |

At eight channels the previous core WNS was −2.4 ps, with −783.6 ps TNS
across 1,109 violating endpoints. The updated design meets setup with the
normal optimization flow. Logic area fell 1.99% and vectorless power fell
1.34%. At two channels logic area fell 0.23% and vectorless power rose
0.36%. Both profiles met the 1 GHz bus and 500 MHz register targets with
0.0 ps and +307.0 ps slack respectively. All ten mapped crossing budgets
passed on each profile. Independent tool processes reopened both final
databases and reproduced the clock-group timing and cell area.

## Whole-DMA regression for register accesses during reset and byte strobes

The two new AXI VIP scenarios close all five previously uncovered lines in
`DmaRegisterBank`. The global-reset scenario holds an accepted payload write
response while software reads discovery, attempts to change IRQ enable and
checks the rejected write's readback. It checks that writing zero and repeating
the reset request both leave reset busy. After releasing the response, software
completes a fresh Copy/Fence and re-enables interrupts.

The byte-strobe scenario uses the generated register address and drives individual
AXI4-Lite beats. An empty write succeeds, each single-byte write returns SLVERR,
and a subsequent full register read confirms the original command base. A
misaligned read returns SLVERR and zero data. A valid write to either 32-bit
half changes exactly that half. RAL readback and a fresh Copy/Fence check the
software-visible result on both bus widths.

Each comparison uses one simulation build and the same seeds. The baseline
includes 76 scenarios at seeds 19 and 41. The 32-bit register profiles also
retain their previous burst-row stress seeds. Each second measurement adds
the two scenarios at both seeds. All profiles use a 64-bit memory bus and
testbench manifest `87c9bc0f0879c09bc53ef0591cf55c39c77b4fa73b6bdd32ae700e62e4478fa5`.

| Channels / register bits | Positive simulations | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 / 32 | 200 → 204 | 1,999 → 2,004 / 2,065 | 1,670 → 1,673 / 1,959 | 776 → 779 / 839 | 241 / 470 | 85,596 → 85,919 / 128,968 | 915 → 929 / 1,336 |
| 8 / 32 | 232 → 236 | 3,354 → 3,359 / 3,517 | 3,069 → 3,072 / 3,699 | 1,481 → 1,484 / 1,625 | 937 / 1,838 | 147,894 → 148,253 / 268,278 | 1,022 → 1,036 / 1,388 |
| 2 / 64 | 152 → 156 | 1,999 → 2,004 / 2,065 | 1,671 → 1,674 / 1,959 | 776 → 779 / 839 | 222 / 470 | 87,101 → 88,122 / 128,968 | 1,027 → 1,073 / 1,472 |

The register bank reached 43/43 lines and 19/19 branches in each profile.
All three regressions rejected all nine checker mutations. Two isolated
two-channel RTL mutations also exercised the new checks. Accepting IRQ-enable
writes while reset was busy passed the existing DMA reset test. Accepting
partial word strobes passed the existing register model test. Each new test
rejected its corresponding mutation at both seeds. Only successful simulations
of the unmodified DUT contributed to the coverage tables.

## Whole-DMA regression for address handling and diagnostic events

The regression uses the two- and eight-channel Wait/maintenance RTL snapshots
identified below. Each profile uses one verification build for both measurements.
The baseline includes the previous 72 scenarios at seeds 19 and 41 and the same
additional burst-row stress seeds. The second measurement adds four scenarios at
both seeds. Coverage databases from checker mutations, RTL mutations and other
elaborations stay outside these merges.

Three scenarios exercise descriptor rejection on every channel. Write32 and
Write64 use misaligned addresses, an aligned Write64 and a Fill overflow the
address range, and a Timestamp with a valid target runs with its timer absent.
The checker reads the event through the ring and verifies the command ID,
reason, zero committed bytes, untouched destination and untouched successor
Fence. The seven stopping-error codes exercised by this RTL profile now have a
cross with the physical channel. The eight-channel baseline covered 48/56
pairs and the added cases covered the remaining eight. The corresponding
two-channel cross went from 12/14 to 14/14. The Fence error scenario now
reports its actual opcode to functional coverage.

The fourth scenario gives the command and event rings identical low address
words and distinct upper words. It checks a Copy, its Fence and the error event
from the following rejected command. Truncating AXI read addresses to 32 bits
in an isolated two-channel RTL build let the low-address version pass at both
seeds. The high-address version detected an unauthorized fetch at the low
alias at both seeds. All four scenarios also passed at both seeds on a
one-channel 32-bit memory profile and a three-channel 128-bit memory profile.

Both builds use testbench manifest `715955bcd556e3abdd4c8bea094508e3df49c3bc58d15862f0bc42ba4e9af1fa`. Each arrow shows covered bins before and after adding the four scenarios. Each row retains the same measured denominators.

| Channels | Successful simulations | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 192 → 200 | 1,990 → 1,999 / 2,065 | 1,664 → 1,670 / 1,959 | 773 → 776 / 839 | 241 / 470 | 81,712 → 85,596 / 128,968 | 809 → 915 / 1,336 |
| 8 | 224 → 232 | 3,345 → 3,354 / 3,517 | 3,063 → 3,069 / 3,699 | 1,478 → 1,481 / 1,625 | 937 / 1,838 | 139,529 → 147,894 / 268,278 | 879 → 1,022 / 1,388 |

On eight channels the memory interface gained 141 toggle directions and the timer-available input gained both directions. The detailed text export from the original 232-run merge reproduced the whole-DMA counts above, including 1,022/1,388 external port toggles.

The eight-channel extracted FSM still has 901 unhit transitions. Of those, 896 are the same 14 unhit arcs repeated across 64 burst rows. The maintenance controller accounts for the other five. All arcs remain in the denominator. The remaining logic holes also include discovery capability reads and global IRQ-enable writes during reset. These MMIO behaviors can be checked independently of burst-row transition reachability.

## Wait and context Drain/Abort

The two- and eight-channel RTL design manifests are
`92e072e7110fd3c926df016a8726c186ce1b9ae6b9b65b410b3ab9b991722737` and
`81060ff060bdd03e91b46ce9e3102a2ec50b5473ce55ced3ebe9589f66c71968`.
Both native backends passed 40 tests. The Wait comparator tests cover all 11
conditions at each width, including the signed boundary and modular counter
wrap. The maintenance tests cover wrapped frontiers, later publications,
retained failure bits, and Abort after Resume but before regrant.

The issued-command Abort scenario holds an accepted Fill write response with
an empty command ring. It checks that maintenance stays busy, releases the
response, and verifies the complete destination and successor Fence. The
parked SG scenario checks discard, absence of a completion write, and reuse of
the same channel by a second SG Copy. Nine directed scenarios passed at seeds
19 and 41 on each of five profiles, including 32-bit memory with two- and
three-beat bursts and 128-bit memory with three channels.

The full AXI VIP suite passed 69 scenarios at each of seeds 19 and 41 on
both the two- and eight-channel profiles. Both regressions rejected all nine
checker mutations. The per-channel Wait/Drain scenario also passed at every
channel count from one through eight. It alternates operand width and exercises
equality, signed comparison and counter wrap as the stalled owner changes.
The first eight-channel run hit the Wait yield and resample transitions only
on channel zero. Rotating the stalled owner hit both on all eight, bringing each
channel to 22/22 checked command transitions. The maintenance operation/result
cross reached 6/6.

The final matched testbench added simultaneous faults on the first and last
channel. Drain reported just the first fault seen, then both after the second
channel parked. A request targeting the bound rings replaced that result with
RingBound. Matching Abort returned Success with a clear bitmap and both owners
completed new work. Two independent two-channel RTL mutations verified these
checks at seeds 19 and 41. Completing maintenance as soon as the command ring
was empty triggered the outstanding-Fill check. Retaining only the lowest
failed bit passed the single-fault check, then returned `0x1` when both
channels required `0x3`. Neither mutant contributed coverage.

The extracted maintenance FSM hit nine transitions. Four
remaining arcs return to Idle through hardware reset; the suite applies that
reset only at power-on. The fifth, Busy to RingBound, would require accepting
a new request while ready is low.

| Channels | Positive simulation databases | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 186 | 1,990/2,065 | 1,663/1,959 | 773/839 | 241/470 | 81,712/128,968 | 809/1,336 |
| 8 | 218 | 3,345/3,517 | 3,062/3,699 | 1,478/1,625 | 937/1,838 | 139,517/268,278 | 879/1,388 |

Adding reset, replay, write-first fault and Fill seeds hit all 14 observed
burst-row transitions on each of the 16 and 64 physical rows. For example, the
first eight-channel sweep hit Read to Free on 25 rows; the final merge hit it
on 64. The table uses the native whole-DMA hierarchy and external port reports.
The native functional XML and merged per-instance bin data agree on all 22
command transitions for each channel. Detailed text reports from the original
186- and 218-run merges reproduce all six coverage counts in the table.

On the two- and eight-channel default bus profiles, a 16 KiB aligned Copy
transferred 2,048 consecutive read beats and 2,048 consecutive write beats.
The patterned Fill transferred 2,048 consecutive write beats. At seed 19 the
descriptor-to-Fence measurements were 2,113 cycles for Copy and 2,094 for
Fill, identical to the corresponding Write/Fill checkpoint. These are
zero-delay simulation measurements on the 64-bit bus.

Fresh static reviews resolved all 101 CDC and 2,018 RDC findings at two
channels and all 269 CDC and 3,958 RDC findings at eight. Each profile has
689 sink bits checked for absence of downstream fanout in its elaborated
netlist. Six negative controls rejected stale identity, a changed or omitted
endpoint, and invalid grouped-sink evidence. These checks cover the RTL and
the specified asynchronous boundaries. Physical timing is qualified separately.

### Maintenance under contention

Two scenario checks were challenged on a two-channel DUT at seeds 97 and 211.
Using the live producer in place of the captured frontier made Drain hang behind
a later, unrelated Wait on the same ring. Checking just the last channel for
retirement made Drain report success while a lower-numbered channel still held
an unsatisfied Wait. Each mutation changed one RTL predicate. The unmodified DUT
passed the same scenario at both seeds with the same testbench.

The maintenance controller previously hit 25 of 26 extracted conditions. The
missing condition was a valid request presented while Busy. The original test
driver rejected this legal input before it reached the DUT. The driver now
holds the next request until handshake. In the backpressure scenario a blocked
Drain completes successfully, followed by an Abort rejected on a bound ring.
The checker observes the Drain result during the ready cycle before the core
accepts the waiting Abort on the next rising edge.

The 72-case AXI VIP suite passed at seeds 19 and 41 on both main profiles.
Each profile rejected all nine checker mutations. The three new scenarios also
passed for every channel count from one through eight at seeds 19, 41, 97 and
211 (96 runs, including the cases in the full suites). Each of the 32
backpressure runs recorded exactly one Drain/Success and one Abort/RingBound.
With the extra row-reset and replay seeds, the final whole-DMA merges contain
only the successful runs below, all from the updated driver.

| Channels | Runs | Line | Condition | Branch | Extracted FSM | Internal toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 192 | 1,990/2,065 | 1,664/1,959 | 773/839 | 241/470 | 81,712/128,968 | 809/1,336 |
| 8 | 224 | 3,345/3,517 | 3,063/3,699 | 1,478/1,625 | 937/1,838 | 139,529/268,278 | 879/1,388 |

Maintenance reached 26/26 conditions on both profiles. Its extracted FSM
remained at 9/14, and the operation/result cross held at 6/6. Each channel
retained all 22 checked command transitions and every physical burst row hit
all 14 observed row transitions. These counts come from the native summaries,
functional coverage data and FSM reports. Detailed text reports from the
original 192- and 224-run merges also contain the maintenance operation/result
covergroup and reproduce all six coverage counts in the table.

### Wait and maintenance timing

The same two design manifests above were synthesized with the Write/Fill
checkpoint's library selection, clock targets and control-budget RAM model.
Both passed all ten mapped crossing budgets. The bus and register setup slack
was 0.0 ps and +307.0 ps respectively in both profiles.

| Channels | Core WNS (ps) | Core TNS (ps) | Violating paths | Logic cell area | Vectorless power (mW) |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 0.0 | 0.0 | 0 | 42,055.999 | 78.2983 |
| 8 | −2.4 | −783.6 | 1,109 | 99,482.407 | 162.816 |

The two-channel profile meets the setup target. The eight-channel profile
misses core setup at 1 GHz. A second query against the saved final database
selected one negative-slack core path per endpoint. Its 1,109 distinct endpoints
reproduce both WNS and TNS. Of these, 639 are request/fetch FIFO storage pins,
237 are channel register pins, 124 are command-engine pins, 106 are Copy window
pins and three are channel IRQ outputs. The rising core reset input launches
620 of the FIFO paths, including 439 request FIFO enables and 181 fetch FIFO
data pins. Synchronous reset release is timed by the integration contract.

The worst register request and Copy paths both have −2.4 ps slack. They run
from the core-side register request address to a ring base and from the engine
owner to the next destination address, respectively. Paths ending at the
context maintenance unit's own registers have at least +25.0 ps slack.
Relative to Write/Fill, logic area increased by 1.51% and 3.16%, respectively.
The estimates exclude physical SRAM area, power and intrinsic timing.

## Scalar writes and patterned Fill

The native execution tests drive descriptors for Write32/64, Fence32/64,
Timestamp and Fill. The scalar tests cover target alignment, end overflow, write
errors, reset drain and a fault retry with the external timer changed. The Fill
test compares each destination byte, checks address-space selection and rejects
a read, duplicate byte, crossing burst or out-of-range write. It also exercises
zero length, range overflow and malformed records.

The initial two- and eight-channel Write/Fill/Timestamp snapshots have design
identities `61fd763274a756a17c496fc4156e8ca6747aff115dedda89f71dea60ff76df1f`
and `ef75eca29825839d38eacbd5c55159258709027d5a77558889d50a0b13b5cc93`,
respectively. The implementation profiles constrain the two timer inputs to the
core clock. Fresh CDC/RDC review matched 99/1,874 findings at two channels and
267/3,700 at eight channels, with zero unresolved in each run. The updated
policies drop four former RDC groups for unconnected write-size sinks. Existing
destinations and reset scopes were rechecked, including flattened endpoint checks
for every retained no-clock sink.

Both native simulation backends passed all 36 tests. At two and eight channels,
each full AXI VIP regression passed 60 DUT scenarios at seed 19 and rejected
all nine checker mutations. Focused regressions at seeds 19 and 41 passed on
five configurations. The 32-bit configurations included two-beat and three-beat
bursts. The latter carries 12 bytes per full row, so an eight-byte Fill pattern
must start at a different phase on the next row. The wide configuration used
three channels and a 128-bit bus. The [throughput measurements](../../docs/rtl/performance.md)
include both payload beats and time to the successor Fence.

| Channels | Design manifest | Line | Condition | Branch | Extracted FSM | External port toggle directions |
| ---: | --- | ---: | ---: | ---: | ---: | ---: |
| 2 | `61fd763274a756a1` | 1,925/1,998 | 1,528/1,846 | 762/829 | 205/456 | 789/1,316 |
| 2 | `1e1d33e0eca0b644` | 1,933/2,009 | 1,530/1,856 | 763/831 | 205/456 | 789/1,316 |
| 2 | `a55a0c6ee20fb4ea` | 1,934/2,010 | 1,532/1,858 | 763/831 | 205/456 | 789/1,316 |
| 8 | `ef75eca29825839d` | 3,239/3,408 | 2,563/3,196 | 1,468/1,615 | 771/1,824 | 835/1,344 |
| 8 | `fc4089b82606bdcb` | 3,247/3,419 | 2,565/3,206 | 1,469/1,617 | 771/1,824 | 835/1,344 |
| 8 | `80fa84226d705e22` | 3,248/3,420 | 2,567/3,208 | 1,469/1,617 | 771/1,824 | 835/1,344 |

Logic counts cover the DMA instance hierarchy. External port counts include
both AXI interfaces and the direct ports. The packed timer input contributes
128 measured toggle directions. The simulated counter exercises its low bits;
native Timestamp tests also check an explicit full-width sample and zero.

### Execution descriptor timing

The control-budget profiles use 1 GHz core and bus clocks and a 500 MHz
register clock. At each channel count the runs use identical synthesis
scripts, timing constraints and technology manifests. All runs below
met the bus and register targets and all ten crossing budgets.
Core slack and TNS are in ps. Area and vectorless
power exclude SRAM area, power and intrinsic timing.

| Channels | Descriptor implementation | Design manifest | Core WNS | Core TNS | Violating endpoints | Logic cell area | Power (mW) |
| ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 2 | Per-channel execution context | `61fd763274a756a1` | 0.0 | 0.0 | 0 | 41,861.837 | 78.38 |
| 2 | Shared descriptor at grant | `fdc3b66db5cba943` | 0.0 | 0.0 | 0 | 43,358.589 | 83.21 |
| 2 | Shared descriptor, direct suspend enable | `1e1d33e0eca0b644` | 0.0 | 0.0 | 0 | 41,444.278 | 76.72 |
| 2 | Fill pattern aligned at burst allocation | `a55a0c6ee20fb4ea` | 0.0 | 0.0 | 0 | 41,432.261 | 77.99 |
| 8 | Per-channel execution context | `ef75eca29825839d` | −26.9 | −259,543.3 | 16,714 | 102,903.865 | 170.93 |
| 8 | Shared descriptor at grant | `fed032ff984d6f2a` | −9.3 | −76,164.3 | 13,678 | 106,730.902 | 190.31 |
| 8 | Shared descriptor, direct suspend enable | `fc4089b82606bdcb` | −11.3 | −38,964.4 | 6,754 | 98,500.461 | 165.75 |
| 8 | Fill pattern aligned at burst allocation | `80fa84226d705e22` | 0.0 | 0.0 | 0 | 96,437.846 | 159.46 |
| 8 | Trial with execution data on the fetch request bus | `c28f105dd603d3af` | 0.0 | 0.0 | 0 | 96,971.674 | 164.99 |

At eight channels the original design's worst paths to the walker, burst
window, execution context and request FIFOs launched from the registered
owner. The original's area and power were already 3.94% and 6.05% above
the preceding SG checkpoint. Capturing the descriptor with the grant
improved eight-channel core slack by 17.6 ps. At two channels it cost
3.58% in area and 6.17% in estimated power. With the direct suspend enable,
two-channel area and power are 1.00% and 2.12% below the original.
At eight channels the direct enable reduced area by 4.28% and power by
3.03% relative to the original. Its worst final path ran from the engine
owner through the burst window to the request FIFO's write data.

The first shared-descriptor implementation saved the active command by
decoding the full next phase. The final eight-channel netlist connected one
channel's event-ring capacity register to another channel's suspend slot.
The revised enable comes directly from the scalar page-fault receipt or the
drained Copy/Fill window. In the revised mapped netlists, none of the 64
event producer registers at two channels or the 256 at eight channels have
a path to the suspend bank. The active descriptor data path to the same
bank has +641.6 ps and +742.8 ps slack, respectively. Reset clears
the grant and the channel phases, which invalidate the active and suspended
descriptors respectively.

The first shared-descriptor version and the direct suspend enable version
each passed 60 DUT scenarios at seed 19 and
rejected nine checker mutations at each channel count. Eight replay, fault
and reset scenarios also passed at seeds 1, 7, 97, 211, 503 and 997 on both
profiles for each version. With two Fills parked concurrently, restoring
slot zero for every owner failed the peer destination-byte check. On the
revised RTL, flipping one saved scalar operand bit failed
`WORD_RETRY_RETAINS_TARGET_VALUE`. Both unmodified replay cases passed.
For every channel count from one through eight, seeds 19 and 41 exercised
a faulting Fence and a parked SG Copy on each physical channel. All 144
channel scenarios reached their successor Fence and passed the data checks.
The SG case also ran a peer command during suspension wherever a peer existed.
Each version delivered contiguous 2,048-beat payloads for 16 KiB Copy and
Fill, with 2,113 and 2,094 bus cycles through the successor Fence. The two-
and eight-channel Copy batches took 4,238 and 16,988 cycles.

The first shared-descriptor version had 101/2,068 and 269/4,208 raw CDC/RDC
findings at two and eight channels. For the direct suspend enable, the
corresponding design manifests are `1e1d33e0eca0b644` and
`fc4089b82606bdcb`, with 101/1,891 and 269/3,722 findings. Both versions
passed source-bound review with zero unresolved findings.

The next implementation rotates each Fill pattern when it allocates the
burst row. It stores the result in the 64 bits that hold the source address
for Copy. The two- and eight-channel design manifests are `a55a0c6ee20fb4ea`
and `80fa84226d705e22`. Source-bound CDC/RDC review closed all 101/1,946
and 269/3,892 findings, respectively. Both native backends passed all 36 tests.
Bypassing the rotation failed the native byte comparison.

Final synthesis for commit `34f5e795` met setup at both channel counts.
Core and bus each reported 0.0 ps WNS and zero violating endpoints. The
register clock had +307.0 ps slack. Relative to the initial Write/Fill/Timestamp
implementation, eight-channel logic area fell 6.28% and vectorless power
fell 6.71%. At two channels the reductions were 1.03% and 0.50%.

The eight-channel netlist shows where the rotation moved. Before the change,
the three low destination bits in each of the 64 burst rows reached the upper
320 payload bits in each of the eight execution FIFO entries. After the
change, the destination bits reached the FIFO address pins and had no path to
the sampled payload pins. The stored source-or-pattern field reached the
same payload pins with +521.4 ps slack. The overall core WNS still rounds
to 0.0 ps, including paths to the FIFO, segment walker and window state.

An eight-channel trial also drove the unused data field of fetch requests
directly from the execution port, removing a payload selection at the shared
request interface. It met the same timing targets, with 0.55% more logic area
and 3.47% more estimated power than the committed design. The committed design
retains the existing request interface logic.

A peer Fill that fit entirely in its window could complete from retained row
data even if the engine restored the wrong descriptor. The replay test now
faults the peer's first burst and submits one more burst than the window can
hold. On the two-channel profile at seed 19, forcing channel 1 to restore
channel 0's descriptor corrupted byte 512, the first byte beyond the eight
retained 64-byte rows. The same test passed on the unmodified design.
On both channel counts the strengthened suite passed all 60 DUT tests at
seed 19 and rejected the nine checker mutations. Each aligned 16 KiB Copy
and Fill again sustained 2,048 consecutive payload beats per active AXI data
channel. The measured descriptor-to-Fence intervals were unchanged at 2,113
and 2,094 bus cycles, respectively.

At every supported channel count (1 through 8), seeds 19 and 41 also passed
the patterned Fill, Fill fault/replay and Timestamp ordering cases. These
48 simulation runs checked 59,341 destination bytes against the software
oracle. The patterned Fill case distributes its 12 commands across the
configured channels, and the replay case uses a peer whenever one exists.

The additional patterned Fill, fault, reset and replay seeds bring the merged
totals to 132 distinct passing simulations at two channels and 147 at eight.
Every reserved burst row entered Write directly from Free on a Fill (16/16
and 64/64). All 14 observed row transitions occurred on every row at both
channel counts. The last missing edge at two channels was Reading → Write
on row 1, where a successful read is retained for a later write. The
multichannel reset case at seed 41 exercised it. Combining the individual
simulation hits by row and transition reproduced both merged FSM reports.
The following whole-DMA totals use the full extraction denominator and
exclude rejected checker mutations.

| Channels | Passing simulations | Line | Condition | Branch | Extracted FSM | RTL toggle | External port toggle directions |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 132 | 1,934/2,010 | 1,537/1,858 | 764/831 | 232/456 | 81,062/128,004 | 789/1,316 |
| 8 | 147 | 3,248/3,420 | 2,569/3,208 | 1,469/1,617 | 928/1,824 | 136,628/264,578 | 835/1,344 |

## SG decoder timing cut

The last restored two-channel DMA with SG had core setup slack of −396.4 ps
at 1 GHz. The worst path selected an owner's segment, subtracted the starting
offset, compared the result with the command remainder, then subtracted the
clipped length. Paths ending at the engine grant lock (−395.6 ps) and payload
start (−356.3 ps) also traversed the segment-length comparison. These are
post-optimization results for the earlier SG implementation, before the AXI
receipt-arbitration fix.

The walker timing experiments instantiated the emitted walker with a registered
owner and one registered descriptor per channel. Every run used a 1 ns clock,
50 ps uncertainty and 300 ps input/output delays.

| Channels | Walker | Post-map WNS (ps) | Post-optimization WNS (ps) | Post-optimization TNS (ps) | Violating endpoints after optimization |
| ---: | --- | ---: | ---: | ---: | ---: |
| 2 | Original single-cycle decode | −300.0 | −207.9 | −121,804.2 | 974 |
| 2 | Registered decode | −96.2 | −31.5 | −93.0 | 3 |
| 2 | Registered decode and list address check in Read | −63.1 | 0.0 | 0.0 | 0 |
| 2 | Above with per-channel span selection | 0.0 | 0.0 | 0.0 | 0 |
| 8 | Registered decode and list address check in Read | −117.9 | −52.5 | −17,918.0 | 1,390 |
| 8 | Above with per-channel span selection | −8.8 | 0.0 | 0.0 | 0 |

Capturing the limiting side on entry to Offer leaves register-to-register and
register-to-output WNS at 0.0 ps on both profiles. Input-to-register WNS is
+40.6 ps for two channels and +5.3 ps for eight. At eight channels the mapped
cell area after optimization falls 5.5% with this change, including the same
descriptor registers. Each single-clock wrapper inherited one ineffective reset
exception. Removing it from a restored final database gave zero timing-coverage
diagnostics and reproduced the reported WNS.

Full DMA synthesis uses 1 GHz core and bus clocks and a 500 MHz register clock.
All designs below include the AXI receipt-arbitration fix. The reported slack,
TNS and endpoint counts in this table are for the core clock.

| Channels | SG change | Design manifest | Mapped WNS (ps) | Mapped TNS (ps) | Final WNS (ps) | Final TNS (ps) | Final violating endpoints |
| ---: | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 2 | Baseline | `61f559b1de2d8b29` | −498.2 | −1,545,745.5 | −385.4 | −1,146,998.1 | 12,655 |
| 2 | Decode/Apply split | `845a857e48a7a671` | −73.0 | −288,546.3 | 0.0 | 0.0 | 0 |
| 2 | Split and registered list-address check | `cdb02e9f0f3277b8` | −43.2 | −79,436.7 | 0.0 | 0.0 | 0 |
| 2 | Above with per-channel span selection | `ecfe6a3a55acf3b0` | −42.7 | −83,809.0 | 0.0 | 0.0 | 0 |
| 8 | Baseline | `ebdfd68f862fbe12` | −411.5 | −6,494,254.2 | −305.0 | −2,693,853.0 | 20,536 |
| 8 | Decode/Apply split | `28fdc70060716bdd` | −126.3 | −1,894,887.5 | −29.4 | −144,037.9 | 12,126 |
| 8 | Split and registered list-address check | `14e71f2e2ae43c51` | −101.0 | −1,133,992.3 | −11.4 | −25,453.2 | 4,593 |
| 8 | Above with per-channel span selection | `77ae085572584afe` | −113.2 | −1,301,349.2 | 0.0 | 0.0 | 0 |

The two-channel baseline's worst optimized path and the eight-channel baseline's
worst mapped path both ran from engine owner selection to the SG remaining count.
After the Decode/Apply split, the slowest two-channel mapped path went through
the linear destination base, offset and length checks to control-address state.
At eight channels the worst mapped path crossed the SG walker on its way
from the selected owner to the engine grant lock. Grouping paths by launch
register also found a fetch read-pointer path to the same lock at −126.3 ps.
The worst path launching from command phase was −121.0 ps. This checkpoint
has critical paths independent of the three owner-select bits.
Final optimization met timing in all three domains for all three two-channel
SG changes. The four completed two-channel runs had bus WNS of
0.0 ps, register WNS of +307.0 ps, and passed the ten constrained crossings.
Control-budget logic area was 43,703.894 at baseline, 43,675.804 after the
Decode/Apply split, 42,864.427 after the list-address cut, and 42,057.769
with per-channel span selection (−3.77% from baseline). Vectorless power was
82.30, 82.66, 80.44 and 78.09 mW, respectively.
At eight channels, the split reduced optimized logic area from 102,575.776
to 100,397.335 and vectorless power from 173.74 to 162.20 mW. Both runs
met the bus and register targets and passed the ten constrained crossings.
The worst optimized core path after the split ended at an SG source cursor's
address register. With the registered list-address check the worst path went
from engine owner selection through span length to the SG remaining-count
subtraction on span completion. This run reported 99,776.102 logic area,
161.80 mW vectorless power, and passed the same ten crossings.
The final eight-channel design with per-channel span selection meets setup
in all three domains. Core and bus WNS are 0.0 ps and register WNS is
+307.0 ps. Its logic area is 99,004.834, down 3.48% from the eight-channel
baseline. Vectorless power is 161.18 mW, down 7.23%. The standard flow used
one final optimization pass on both the two- and eight-channel designs.
Restoring each final database reproduced nonnegative setup slack for paths
ending in fetch, the engine, the SG walker, the payload window and the
remaining core registers. Each design passed all ten mapped crossing checks.
The RAM boundary models account for pin loading. Physical SRAM area, power
and intrinsic timing remain outside these pre-layout estimates.

Splitting Decode and Apply reuses the 16-byte entry register and adds one
core cycle per decoded endpoint entry in each traversal. Read now qualifies
the registered list address before issuing a request, using the existing
request cycle. The following results include per-channel span selection and use
RTL design manifests `ecfe6a3a55acf3b0` (2 channels) and `77ae085572584afe`
(8 channels). Each profile passed 50 tests at seeds 19 and 41 and rejected
all nine checker mutations. Only the 100 positive runs entered each full-suite
coverage merge.

| Channels | Command edges | SG edges | Extracted FSM transitions | Line | Branch | Condition | RTL toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 40/40 | 22/22 | 170/456 | 96.62% | 92.12% | 81.80% | 59.73% | 64.08% |
| 8 | 160/160 | 88/88 | 667/1,824 | 95.19% | 90.93% | 78.54% | 46.83% | 66.23% |

The eight-channel stress run added 40 positive cases across eight seeds.
Another 48 seeds exercised window fault/replay. Combining their extracted
transition hits with the main suite reaches 762/1,824 (41.78%). All 64 physical
payload rows took both the read retry and write retry transitions. The new SG
cases checked index exhaustion and error priority, table-address overflow and
alignment, overflow of the used payload interval, an empty fragment at the
address limit and a valid clipped tail. Both tests also passed on one 32-bit
memory channel and three 128-bit memory channels. All 35 native RTL tests
passed on both simulation backends.

Two isolated DUT mutations on the list-address cut checked that scenario before
the span-selection change. Allowing
an invalid metadata request to issue triggered the control-tag double-accept
assertion. Reporting an exhausted list as InvalidLength triggered the event
checker, which expected LengthMismatch. Repeating each mutation at seed 41
reproduced its first failure.

The parked-span scenario faults the first write while the source segment is
shorter than the destination segment. A peer completes a segmented Copy,
then the owner resumes. Software checks the saved bytes, remaining spans and
final Fence on each owner. Changing the selector to one shared bit caused an
unauthorized read at seeds 7 and 23. An independent simulation compared both
walkers on every clock edge of the eight-channel DMA for 20 runs. All cursor
states, metadata accesses and qualified span outputs agreed through peer
execution, fault and reset.

At both main seeds the linear throughput measurements matched the earlier RTL
cycle for cycle. An aligned 16 KiB transfer sustained one 64-bit beat per bus
cycle on both R and W over 2,048 beats, with 2,113 cycles from descriptor to
Fence. The eight-channel batch at seed 41 took 16,988 cycles from the first
descriptor to the last Fence for 128 KiB. These measurements exercise the
linear fast path.

The one-channel native CopyEngine bench also measured a 24-byte transfer
with a fixed memory responder. From command acceptance to the final write
receipt, linear/linear took 8 core cycles before and after the change.
With one SG endpoint the count rose from 55 to 61 cycles, and with two SG
endpoints it rose from 88 to 96. The corresponding counts of memory
requests stayed at 2, 12 and 22. The SG cost falls on the entries decoded
during validation and execution.

At seed 73, configurations with 4, 5, 6 and 7 channels each passed seven
cases covering SG boundaries and recovery, mixed Copy, reset with reordered
write responses, and multichannel throughput. The parked-span case also passed
on the one-channel 32-bit and three-channel 128-bit memory profiles. A separate
eight-channel run repeated the zero-delay 128 KiB batch and the withheld-B
reset case at 16 seeds. All 32 runs passed. The batch took 16,988 bus cycles
at every seed.

The source-bound crossing reviews left zero unresolved findings. The two-channel
review covered 99 CDC and 1,804 RDC findings, and the eight-channel review
covered 267 CDC and 3,490 RDC findings. The SG change removed two temporary
decoded payload fields from the unconnected-sink report. The connectivity
query verified zero downstream sequential endpoints for every remaining
reported unconnected sink bit on the corresponding elaborated design.

### Reset of a parked burst window

Testbench manifest `74e63c28bccdbde7` adds a second recovery path to the
window replay scenario. Software faults a read or write after the first
window, observes FaultStatus, then resets the channel. It reconfigures the
same rings and checks a fresh Copy that wraps the window, including its
entire payload and successor Fence. Seeds 19 and 41 passed all 51 tests
on both the two- and eight-channel RTL above. Each profile rejected the
nine checker mutations.

The extracted FSM coverage reached 184/456 on two channels and 739/1,824
on eight at the two main seeds. Twenty-four extra reset seeds on eight
channels brought the union to 853/1,824. Every one of the 64 physical rows
transitioned from Read to Free and from Write to Free. Running the 40-case
stress set on the same simulation build raised the union to 864/1,824
(47.37%). All 13 observed row transitions were hit on all 64 rows, and the
four error-code transitions were hit on every channel. The extraction
denominator includes the unobserved edges. The one-channel
32-bit and three-channel 128-bit memory profiles also passed both the
reset and resume cases. In a two-channel DUT mutation, keeping the fault
latch through reset and command start let the ordinary resume test pass.
The reset case detected the missing Fence for the replacement command at
both seeds 19 and 73.

The remaining 15 unhit transitions were the same on every row. Ten
conflict with the read-issue and receipt predicates described below. Of the
other five, three enter Writing from Free, Read or Done. A forwarded write
requires a successful Reading receipt, and a buffered write requires a
prepared RAM read for that row. For Reading → Free, channel reset must first
drain its outstanding read. Done → Read would require retiring a previously
completed head and reallocating that same row on the same edge. In the
170-run checkpoint below, the long and mixed Copy cases exercised same-edge
reuse as Writing → Read. Only nine test classes entered Done, all during
reset, payload error or window replay. The union of individual simulation
hits matched the merged report by row and transition. Reachability of
Done → Read remains open. All 28 transitions per row remain in the
coverage denominator.

### SG error progress across spans

Testbench manifest `e0c6a834503563f2` adds a read error on the first beat
of a second SG span and a write error after 4 KiB of that span. The first
event must report one completed beat. The second must report that beat plus
4 KiB. On each channel the checker compares every destination byte in those
prefixes and checks the event identity and code. At seeds 7 and 73 this
accounted for 4,104 bytes per run on one 32-bit channel, 8,224 on two 64-bit
channels, 12,384 on three 128-bit channels, and 32,896 on eight 64-bit
channels. Two independent RTL mutations omitted either the earlier span or
the current span's committed progress. Each failed the event check at both
seeds.

The two main seeds passed all 52 tests and rejected nine checker mutations
on each of the two- and eight-channel profiles. The whole-DMA extracted FSM
coverage was 185/456 and 745/1,824, respectively, before adding stress seeds.
The combined eight-channel report retains 168 distinct passing simulations
from that build, including 104 main, 24 reset and 40 mixed stress runs. It reports
95.19% line, 90.93% branch, 78.64% condition, 47.15% RTL toggle and 66.23%
external port toggle. Its 864/1,824 FSM transitions match the independent
union by row and edge. Rejected mutations were excluded from this merge.

### Command ring admission

Testbench `8ba42bbc064004b1` checks the AXI4-Lite error response and
enable readback for each invalid command ring geometry in the scenario.
A valid Copy and Fence on the same channel then verify that the rejected
enable left the ring configurable. All 53 tests passed at seeds 19 and 41
on both the two- and eight-channel designs. Each profile rejected nine
checker mutations. The same admission test passed on three channels using
64-bit AXI4-Lite at seeds 7 and 73. Removing the command ring's extent
overflow check caused both seeds to fail on a two-entry ring based at the
last aligned address.

The eight-channel merge for this build contains 170 distinct passing runs
(106 main, 24 reset and 40 mixed stress). The command geometry cases exercised
56 additional condition bins and 8,342 additional RTL toggle bins compared
with the 168-run checkpoint. Whole-DMA coverage reached 80.44% condition and
50.16% RTL toggle. Line remained at 95.19%, branch at 90.93%, external port
toggle at 66.23%, and the extracted FSM at 864/1,824 (47.37%). Each of the
eight channels exercised all 20 command and 11 SG phase transitions.

To reproduce that merge, use the same eight-channel simulation build for
all three invocations of `flow/regression.sh`. Merge only passing DUT runs.

| Test selection | Seeds |
| --- | --- |
| All 53 cases in `flow/tests.list` | 19, 41 |
| `pdma_window_reset_test` | 1, 3, 5, 7, 11, 13, 17, 23, 29, 31, 37, 43, 47, 53, 59, 61, 67, 71, 79, 83, 89, 97, 101, 103 |
| `pdma_mixed_copy_test`, `pdma_sg_range_test`, `pdma_sg_recovery_test`, `pdma_reset_reordered_b_test`, `pdma_window_replay_test` | 1, 7, 11, 23, 53, 97, 211, 503 |

A separate eight-channel build varied synchronizer sampling latency by zero
or one destination cycle. Seeds 7, 41 and 73 each passed eight scenarios
covering SG park/replay, cross-span error progress, reset with a withheld B,
multichannel IRQ and linear throughput. All nine checker mutations were
rejected. Over 2,048 beats the 16 KiB copy had zero read gaps across all six
throughput runs. Total write gaps were 0–1 bus cycles with equal clocks and
1–2 with the core at half the bus frequency. This simulation-only build has
its own results, separate from the production RTL coverage above.

## Execution state coverage

At `4dc13e46` the automatic FSM report covers two families in `CopyWindow`.
Each retained payload row contributes 28 candidate edges. Each channel also
contributes four error-code edges (enter/clear a permanent read or write error).
The same 44 tests and seeds 19 and 41 give the following breakdown.

| Channels | Row state values hit | Row transitions hit | Error-code transitions hit | Total transitions hit |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 80/96 | 117/448 | 4/8 | 121/456 |
| 8 | 274/384 | 360/1,792 | 4/32 | 364/1,824 |

Two effects account for the low score. For example, the eight-channel report
counts ten edges per row that conflict with the row update guards. Only a
row in Read can issue a read and become Reading. Only a successful response
to Writing can produce Done. Only a receipt for Reading or Writing can set
Write. The report includes four, three and three incompatible source states
respectively for those destinations, spanning 640 candidate edges across the
64 rows. All remain in the native denominator.

There are also real stimulus gaps. At this checkpoint all 64 rows exercised
read issue, but only two exercised the Reading-to-Read retry edge. Only channel
zero exercised the permanent payload read/write errors. The expanded cases
target those errors on every channel and replay reads and writes after a full
window of payload. The independent command and SG phase covergroups record
per-owner transitions that native extraction misses in packed contexts.

At seed 7 the two- and eight-channel profiles both passed the permanent Fence
write error, invalid event-ring geometry and window replay scenarios. Window
replay checked 4,352 and 17,408 payload bytes respectively. A separate SG
fault/resume/reset run on each profile hit 8/20 command edges and 9/10 SG
edges across the design. That scenario uses two SG endpoints, so it did not
exercise the walker's linear-endpoint decode edge. These focused runs verify
the new probes; the table above remains the earlier full-suite baseline.

At `67b980e8` the 47-test suite passed at seeds 19 and 41 on each profile.
The extracted FSM reached 168/456 transitions on two channels and 663/1,824
on eight. The permanent read/write error-code edges were covered on every
channel. The command covergroup reached 20/20 across the design, but only
channel zero hit all 20. Each peer missed Fence fault, Fence resume, SG list
error and publication of the second fragment of an event. All channels
hit the 10 selected SG walker edges.

The per-channel regression places each channel's first event across its own
4 KiB boundary. It checks the error's identity and code, one consumer advance,
and the untouched adjacent slot. The SG validation and Fence fault/resume
scenarios also run on each owner. The W-before-AW test checks the ordering
observation separately for each faulting Fence.

With testbench manifest `28ffa369e73dc00b` and the same two seeds, both RTL
profiles passed all 94 runs and rejected all nine checker mutations per profile.
The command and SG columns sum the bins **per channel**. The remaining columns
use the whole-DMA metrics defined in the verification README.

| Channels | Command edges | SG edges | Extracted FSM transitions | Line | Branch | Condition | RTL toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 40/40 | 20/20 | 170/456 (37.28%) | 96.50% | 91.83% | 81.40% | 56.05% | 64.08% |
| 8 | 160/160 | 80/80 | 667/1,824 (36.57%) | 95.09% | 90.72% | 78.19% | 42.12% | 66.23% |

Eight additional seeds (1, 7, 11, 23, 53, 97, 211, 503) ran the eight-channel
window replay scenario. Taking the union of hits by extracted machine and edge
adds 71 transitions to the two-seed result, reaching 738/1,824 (40.46%).
Read retry (`Reading → Read`) reached 55/64 rows and write retry
(`Writing → Write`) reached 50/64. Each run checked payload data after Resume.
The native transition denominator is unchanged throughout.

## Mixed Copy traffic and channel configuration lifetime

Each mixed run submits eight checked tasks per physical channel. Each channel
uses every Linear/SG endpoint pair with Fence polling and with a Trap after the
Fence. The order, source and destination split points, contexts and AXI delays
vary with the seed. The register case separately verifies that disabling a
configured channel retains its ring-context lock. It checks the actual write
error, retained value, reset clearing and a subsequent DMA fetch using a
replacement context on every channel.

At seeds 1, 97 and 211 the mixed runs also measured memory-pin handshakes.
Across those three runs, two channels produced 95 RLAST overtakes and 81
switches of RID after a nonterminal beat. Eight channels produced 662 and 588
respectively. Both profiles reached eight outstanding reads. The mixed runs
saw zero B overtakes. The independent reset case at seed 41 held one
channel's B and observed two peer B overtakes on each profile before releasing
the held response. The peer Fence, target reset-busy state and eventual reset
completion were checked in that case.

The first run with separate IRQ service coverage reached 3/3 result bins
across the design. The per-instance report showed only channel zero had
serviced a fatal interrupt. The fatal tests now trigger command-read and
event-write failures on each channel in turn and require a healthy peer to
finish before software resets the failed channel. Group detail is generated
for fully covered group types as well, so a missing instance bin stays visible
even when the type-level percentage reaches 100%.

The final testbench manifest starts with `04570a4cfcec9f76`. Against the
same RTL snapshots as the AXI receipt checkpoint below, all 44 DUT tests
passed at seeds 19 and 41 on each profile. Each coverage merge contains 88
passing runs. Each profile also rejected all nine checker mutations.

| Channels | Checked endpoint pair × completion path × channel | IRQ results across instances | Line | Branch | Condition | Extracted FSM transitions | RTL toggle | External port toggle |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 16/16 | 6/6 | 96.14% | 91.34% | 80.82% | 26.54% | 54.86% | 64.08% |
| 8 | 64/64 | 24/24 | 94.88% | 90.46% | 77.18% | 19.96% | 41.95% | 66.23% |

The IRQ counts require all three checked service results on each physical
channel. On eight channels the control/register subtree's branch coverage
increased from 85.14% to 87.74%. Extracted FSM coverage stayed at 364/1,824
transitions. Explicit coverage of command and SG lifecycle transitions across
stall, fault, resume and reset remains open.

## AXI read/write receipt arbitration

The eight-channel run at seed 41 exposed a one-cycle delay between a payload
RLAST and its dependent write. At burst index 29 the endpoint accepted RLAST
and B on the same edge. Its previous uncontended read grant had given the next
tie to B. The read receipt waited a cycle before crossing to the core. With
continuous traffic thereafter the write stream could sustain one beat per
cycle, but could never recover that cycle. At seed 11 an immediately following
descriptor RLAST also saw RVALID high and RREADY low while the B won the grant.

The merger now records when a B actually waits behind a read. An initial tie
forwards R and a waiting B takes the next available grant, including after a
downstream stall. `ReceiptPriorityTest` reproduced the dropped RREADY cycle
on the previous RTL. As a sensitivity check, unconditional read priority
failed its deferred-write assertion. All 35 native tests passed on CC (stride
1 validation) and Cranelift with the fix.

On the corrected eight-channel DUT, burst 29 at seed 41 went from 13 to 12
bus cycles between its last R and first W handshake. At seed 11 the blocked
RLAST cycle disappeared. The original write budget and Fence/data checks were
unchanged. Of 11 matched throughput seeds (1, 7, 11, 19, 23, 41, 53, 97, 211,
503, 997), five had failed before the fix (1, 11, 23, 41, 97). All 11 passed
afterward. In each run channel 0 transferred 2,048 beats in 2,216 cycles per
direction with 168 peer descriptor R beats. All eight tasks passed the memory
and Fence checks, and their 128 KiB batch took 16,988 bus cycles from first
descriptor to last Fence.

Both profiles passed all 42 DUT scenarios at seeds 19 and 41 and rejected all
nine checker mutations per profile. The whole-DMA instance reports each merge
84 passing runs. The design digests below identify the corrected snapshots.

| Channels | Design digest (prefix) | Line | Branch | Condition | Extracted FSM transitions | RTL toggle | External port toggle |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | `61f559b1de2d8b29` | 95.94% | 90.97% | 80.30% | 26.54% | 53.05% | 62.90% |
| 8 | `ebdfd68f862fbe12` | 93.85% | 88.27% | 75.14% | 19.96% | 38.77% | 65.07% |

## Whole-DMA coverage at `a26e1f99`

The 32-bit register / 64-bit memory profiles ran the same 42 DUT tests at
seeds 19 and 41. The two-channel regression passed 84/84. The eight-channel
regression passed 83/84 and failed one throughput check. Each profile also
rejected all nine checker mutations. Only passing DUT runs contributed
coverage, with a separate native merge per elaboration.

| Metric (covered / measured) | 2 channels, 84 runs | 8 channels, 83 passing runs |
| --- | ---: | ---: |
| Line | 1,890 / 1,970 (95.94%) | 3,172 / 3,380 (93.85%) |
| Branch | 735 / 808 (90.97%) | 1,407 / 1,594 (88.27%) |
| Condition | 1,385 / 1,728 (80.15%) | 2,307 / 3,078 (74.95%) |
| Extracted FSM transitions | 121 / 456 (26.54%) | 364 / 1,824 (19.96%) |
| Toggle across the RTL instance tree | 70,044 / 132,052 (53.04%) | 107,692 / 277,830 (38.76%) |
| External DMA port toggle | 746 / 1,186 (62.90%) | 790 / 1,214 (65.07%) |
| Current scenario covergroup | 18 / 19 bins | 18 / 19 bins |

RTL counts span the AXI-Lite frontend, per-channel registers, command fetch
and arbitration, shared execution, CDC transport and memory bus endpoint,
including their shared-cell instances. External port counts combine direct
top ports, register bus signals and memory bus signals. For eight channels
these contribute 29/44, 182/312 and 579/858 toggle directions respectively.
Unused port bits remain in the denominator. The [report guide](README.md)
describes the instance scope and how to locate missing bins.

| Eight-channel RTL instance | Line | Branch | Condition | Toggle |
| --- | ---: | ---: | ---: | ---: |
| AXI-Lite frontend | 97.80% | 90.62% | 82.18% | 41.43% |
| Control and channel registers | 89.36% | 85.14% | 66.42% | 19.70% |
| Commands and execution | 95.90% | 90.50% | 78.59% | 30.98% |
| CDC transport | 100.00% | 100.00% | 98.35% | 90.82% |
| Memory bus endpoint | 96.99% | 89.26% | 87.18% | 82.02% |

The eight-channel `pdma_multichannel_throughput_test` at seed 41 observed
2,048 payload beats in each direction. There were 168 read gaps, 169 write
gaps, 168 competing descriptor beats and zero additional write-cycle allowance.
An isolated replay at this revision and at the pre-SG revision `9f2ee362`
reproduced the same counts and failure. The receipt arbitration fix above
closes this failure on subsequent RTL.

Three gaps matter for subsequent regression work.

- One unexercised control case is changing a locked channel's ring
  context. A frontdoor check can verify the access error and the retained value.
- Native FSM extraction found only `CopyWindow` state variables. It saw
  84/102 states with two channels and 284/408 with eight. Command and SG
  phases held in packed contexts need explicit transition coverage.
- `IRQ_NOTIFICATION` was the sole missing scenario bin. Software checks the
  interrupt cause and resolves a successful Trap/Fence to a task success
  before that collector samples. Channel IRQ service needs its own observation
  point. Directed scenarios passed for ring wrap, peer IRQ, global reset and
  a peer write response overtaking a retained response during reset. The 19
  task bins do not measure combinations of these behaviors. See the
  [whole-DMA coverage requirements](requirements.md#whole-dma-coverage-review).

## Independent scatter/gather Copy

With the upgraded compiler at PDMA checkpoint `9f2ee362`, the pre-SG
two-channel snapshot passed review of 99 CDC and 1,584 RDC findings. The
eight-channel snapshot passed review of 267 CDC and 3,054 RDC findings.
Each pass used its own RTL identity and flattened endpoint evidence.

The SG RTL passed 34 native tests on each of CC (validation stride 1) and
Cranelift at seed 23. The direct engine tests exercise independent list starts,
four endpoint combinations, a permanent write error after 16 committed bytes,
a zero-length SG command, and channel reset with an accepted list read still
outstanding. The late failed list receipt permitted channel cleanup and a fresh
Trap. The model checks passed for SG copies (3), range validation (3),
SG faults (4), multichannel SG reset (1) and single-channel scenarios (3).

With the 64-bit memory port at seed 19, the 2- and 8-channel UVM suites each
passed all 42 DUT tests and rejected nine checker mutations with their expected
diagnostics. In both configurations all three SG tests also passed at seeds
11 and 97 with independently randomized clock timing. They further passed for a
1-channel 32-bit memory port (one slot, two beats) and a 3-channel 128-bit port
at seed 41. The source and destination place their logical first fragment at
different physical offsets. The memory monitor denies access to unselected
table entries. A late destination validation error permits no payload read or
write. A faulting payload write retains its bytes across source mutation;
a peer can complete before the owner resumes or resets.

For both 64-bit configurations the zero-delay long, short, batch, clock-ratio
and multichannel throughput measurements matched the pre-SG toolchain baseline
at the same seed. An aligned 16 KiB linear Copy on one active channel took
2,048 beats and 2,048 bus cycles per payload direction. First descriptor AR to
Fence B took 2,113 cycles. Four 64-byte Copy/Fence pairs took 285 cycles.
These measurements cover the linear path. SG additionally pays for list
validation, traversal and span boundaries.

| SG configuration | Design digest (prefix) | Emitted RTL digest (prefix) | CDC reviewed | RDC reviewed | Unresolved CDC / RDC |
| --- | --- | --- | ---: | ---: | ---: |
| 2 channels | `9ce3260ae1e8f610` | `a1034f07b4c90645` | 99 | 2,067 | 0 / 0 |
| 8 channels | `275843cda5db6573` | `810e3035e4935562` | 267 | 4,080 | 0 / 0 |

The walker introduces no clock crossing. RDC reports additional paths to the
three 64-bit fields of its local decoded cursor and changes the path counts
for existing sinks. In each configuration a flattened connectivity query
confirmed zero downstream sequential endpoints for every one of the 817 bit
selections reported as unconnected. The review matches the exact endpoint,
source reset, destination clock classification and path count for each group.

### SG synthesis at `a26e1f99`

Both control-budget runs on the SG snapshots above reached their five-hour
limit. The two-channel run saved the post-optimization database. Restoring it
reproduced the clock-group results below. The eight-channel run was still in
mapping and produced no mapped checkpoint.

| Two-channel clock | Target period | Worst setup slack | Violating paths |
| --- | ---: | ---: | ---: |
| Core | 1 ns | −396.4 ps | 10,361 |
| Memory bus | 1 ns | 0.0 ps | 0 |
| Register bus | 2 ns | +307.0 ps | 0 |

The worst paths start at the registered execution owner and end in the
per-channel SG walk state, including `remaining`. Core total negative slack
is −1,179,930.6 ps. The mapped-cell library audit passed. Logic cell area was
43,670.385 in the library's area units. The restored database gave a vectorless power estimate of
81.79 mW and passed the mapped crossing checks for 10 mailbox/FIFO paths, five
held-data paths and 10 synchronizer chains. Both estimates exclude the
8,192-bit payload SRAM; its area, power and intrinsic timing remain open.
These results precede the AXI receipt arbitration change at `4dc13e46`.

## Active-high interrupt lines

On the two-channel DUT at seed 41, the stock JarvisUK level monitors verified
six directed cases. Unmask or enable exposed a retained Trap immediately, W1C
lowered its line, and two completed batches shared one IRQ while their handler
was blocked. Channel reset cleared an asserted Trap. Enabling IRQ on a stopped
channel exposed the error after software had already consumed the event.
A blocked channel handler left its peer operational, and a device fatal reached
its own handler. Native Veryl tests passed on both CC and Cranelift (32 each).
The device-fatal test observed the asserted level for twelve additional core
cycles. The earlier delivery-handshake evidence below describes its own revision.

At `11508d89`, the 2- and 8-channel seed 19 runs each passed all 38 DUT
scenarios and rejected all eight checker mutations with their expected diagnostic.
Fresh snapshots reproduced all 49 compiled SystemVerilog files per configuration.
With zero AXI delay and one active channel, both configurations transferred an
aligned 16 KiB Copy at 8 bytes per bus cycle in each direction. Each payload
stream used 2,048 cycles with zero bubbles. Descriptor to Fence took 2,113
cycles, and four prepublished 64-byte Copy/Fence pairs took 285 cycles from
first descriptor to last Fence. These match the earlier handshake checkpoint.

The CDC and RDC checks on the regenerated snapshots completed as follows.

| Channels | CDC findings reviewed | RDC findings reviewed | Unresolved CDC / RDC |
| ---: | ---: | ---: | ---: |
| 2 | 99 | 1,584 | 0 / 0 |
| 8 | 267 | 3,054 | 0 / 0 |

Each channel IRQ and the fatal IRQ are outputs timed against `core_clk`. The
port constraints follow the removal of the ready inputs. Each check first
rejected the prior review's source identity, then passed with the same reviewed
endpoints and reasons bound to the current snapshot. In each configuration,
a fanout query on the elaborated design confirmed zero downstream sequential
endpoints for all 625 bit selections in the unconnected RDC groups. The external
interrupt controller and its clock crossing are outside this DMA boundary.

Both configurations met the pre-route setup targets of 1 GHz for core and bus
and 500 MHz for registers. The first eight-channel run timed out during
mapping. A fresh run completed from the same snapshot with the same synthesis
and timing settings and a longer wall-clock budget. Each configuration passed
all ten crossing, five held-payload and ten local synchronizer timing checks.
The control-budget area and vectorless power estimates exclude physical Copy SRAM.

| Channels | Worst setup slack (ps) | Worst channel IRQ slack (ps) | Fatal IRQ slack (ps) | Mapped cell area | Vectorless power (mW) |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 0.0 | 69.8 | 403.5 | 38,460.174 | 73.211 |
| 8 | 0.0 | 0.0 | 336.2 | 90,445.824 | 147.636 |

In both configurations the worst path to each channel IRQ starts at its event
ring's producer or consumer pointer. At two channels the output margins were
69.8 and 87.2 ps, compared with 446.9 ps on each registered handshake output.
At eight channels the tightest paths ran from the channel 3 consumer pointer
to `irq[3]` and the channel 4 producer pointer to `irq[4]`. Both reported
0.0 ps of slack, and `irq[1]` had 0.1 ps. All three clock groups had zero
setup violations. These IRQ paths warrant a post-route check.

The two-channel Trap handshake baseline measured 38,443.733 in cell area
and 73.378 mW. The available eight-channel baseline predates Trap and measured
86,309.130 and 141.226 mW. Its deltas of +4.79% in area and +4.54% in power
cover both the addition of Trap and the change to level IRQs.

## Earlier per-source service on the superseded handshake interface

With one shared IRQ service, holding channel zero's software event-consumer lock
caused channel one's IRQ wait to time out at seed 41. Both channels had already
published their error events. With one service per source, the same test passed
on the two- and eight-channel builds. Every peer consumed its event through
its own ISR before the test released channel zero.

Two further scenarios passed at one, two and eight channels with the same seed. One accepted
two Trap notifications on a single channel while its first handler was blocked,
then checked both Fence markers and both payloads. The other injected a reserved
memory response reason on a descriptor fetch. It observed the global fatal
register and exactly one device-fatal ISR while the channel Trap ISR was blocked.

At seed 19 the two- and eight-channel builds each passed all 38 DUT scenarios
and five TB selftests. Each build rejected all eight checker mutations with
their expected diagnostics.

## Earlier Trap execution and notification-handshake checkpoint

The Rust system scenario submits Copy, Fence and Trap, observes one channel interrupt,
and checks the Fence and copied data without consuming an event. The six model IRQ
tests also pass. In the native RTL test the next Trap is already at the head while the
preceding Fence write response is withheld. The original RTL failed at
`TRAP_EXECUTED_AT_ACCEPTANCE` after the response was released. The updated RTL
passes that check, rejects a Trap with nonzero reserved bytes, and retains a new Trap
when its cause is acknowledged on the same core edge. CC and Cranelift each ran
32 native DMA tests with no failures.

The interrupt scenario publishes a three-command batch on every active channel.
Its watchdog allows one Copy service budget per competing channel. With an
unscaled budget the eight-channel seed 19 run expired while the shared engine
was still issuing byte transfers for a peer, before channel zero issued its Fence.
The same seed reproduced all 650 AXI read/write address issues up to the original
timeout (direction, ID, address and size), then issued channel zero's Fence32.
With the per-channel budget it checked 16 tasks and 1,024 payload bytes
across the two rounds. Each round required an interrupt from every channel.
At seed 41 both configurations also passed all three directed Trap scenarios.
They check delivery with the event mask set, sticky cause across repeated delivery,
no replay on unmask/enable, W1C with a notification pending, coalescing under
IRQ backpressure, and channel-reset clearing.

At seed 19 each configuration passed all 36 DUT scenarios. Both builds also
rejected all eight checker mutations with their expected diagnostics.

The aligned 16 KiB Copy on each configuration took 2,048 bus cycles
in each data direction, with zero bubbles and 2,113 cycles from descriptor to
Fence. Four prepublished 64-byte Copy/Fence pairs took 285 cycles through the
last Fence. Both workloads retained the prefetch checkpoint's cycle counts.

The two- and eight-channel CDC/RDC reviews covered the new RTL snapshots. They
reviewed respectively 99/1,584 and 267/3,054 CDC/RDC findings, with zero unresolved.
The rules and endpoints matched the prefetch checkpoint. Only the source identities
in the two review files changed.

## Channel-owned prefetch and DMA-owned AXI master

The AXI4-Lite register frontend ships in `common_cell 0.2.0`. DMA owns descriptor reservations, AXI memory identity, burst assembly, tracking and lifecycle. PDMA and `tech_cell_generic 0.1.1` resolve the same published common-cell revision. Resolving from an empty dependency cache and without a lockfile reproduced the committed PDMA lockfile.

At default FIFO depth two, the CC and Cranelift backends each passed 31 DMA tests, 12 shared-cell tests and three generic RAM provider tests. Fresh two- and eight-channel builds using the published dependencies each reproduced all 49 SystemVerilog compilation units byte for byte from the November 20 candidate, with identical profile settings, constraints and passive checkers. Directed tests withhold all reads until two descriptor rows are reserved, interleave data beats, reverse B completions, stall AR across a priority change, and reset one channel with two fetch segments outstanding while its peer completes a Fence.

Each 2- and 8-channel configuration passed all 33 DUT scenarios at seed 19 and rejected all eight checker mutations with their expected diagnostics. The multichannel Copy, park, channel reset and global-reset-peer scenarios also passed seeds 7 and 41 on both configurations. The standalone SV Copy/Fence/reset smoke passed on the default profile. All eight channel counts elaborated and ran the multichannel Copy scenario. The one-channel 32-bit profile at depth one and the three-channel 128-bit AXI4 profile at depth three each ran the four focused multichannel scenarios and rejected all eight checker mutations.

With random VIP delays at seed 19, the multichannel Copy scenario reached eight outstanding ARs on both configurations. The 2-channel case recorded 13 out-of-order read completions and seven RID changes within unfinished bursts. At 8 channels these counts were 129 and 89. Maximum outstanding AW was four and seven respectively. These scenarios observed zero B overtakes. A separate DUT scenario holds one old write response across channel reset. A peer completes its Copy and publishes its Fence while that B is still withheld. The reset-busy bit stays asserted until the old B is returned. Both 2 and 8 channels observed two B overtakes at seeds 19 and 41. The AXI endpoint's native test independently checks the returned tags.

Fresh CDC/RDC runs against the published two-channel snapshot reviewed 99 CDC and 1,584 RDC findings. At eight channels the counts were 267 and 3,054. All four runs had zero unresolved findings. Only the source identity changed in the review files. Their endpoint lists, including the unconnected RDC sinks checked bit by bit for zero fanout, and their acceptance criteria stayed the same.

The prefetch control-budget synthesis met the 1 GHz core and bus and 500 MHz
register setup targets at both two and eight channels, with 0 ps worst slack.
At two channels, mapped cell area rose from 29,500.674 to 38,980.067 (+32.1%)
against the November 19 default two-channel profile. Vectorless power rose from
58.32 to 73.74 mW (+26.4%). At eight channels the mapped area was 86,309.130
and vectorless power was 141.23 mW. These figures exclude the physical Copy
SRAM. Workload power and routed timing remain unqualified.

See [the measured workload comparison](../../docs/rtl/performance.md) for payload utilization, batch latency and the depth-one comparison.

## Earlier shared-endpoint experiment

The preceding local review candidate moved both endpoints, their tests and the passive
ready/valid property into `common_cell`. The published 0.1.0 package predates
these endpoints. These checks used local package sources. Updating the native
lockfile after release also requires a compatible `tech_cell_generic` dependency.

Both native simulators passed 16 shared-cell tests and 24 DMA tests each.
The new ordering test admits two two-beat reads followed by a write, returns
the write first and stalls its receipt. Both read receipts subsequently
deliver their original tags and complete data in request order.

Across 15 integration profiles, all 49 generated SystemVerilog compilation
units per profile matched the preceding endpoint checkpoint after normalizing
the package prefix and ignoring comments and whitespace. The profile inputs
matched byte for byte. The mapped synthesis results below are from the
preceding checkpoint.

Fresh DUT simulations on the two-channel, eight-channel and two-channel AXI4
profiles passed 12 scenarios and detected all 24 injected checker failures.
Each zero-delay 16 KiB Copy transferred 2,048 read and 2,048 write beats in
2,048 bus cycles per direction, with 2,161 cycles from descriptor to Fence.
The two- and eight-channel CDC/RDC reviews reproduced the counts in the next
section, with zero unresolved findings. The standalone mailbox CDC check
reported zero findings.

## AXI endpoint extraction — local review candidate

The local `bus_cell` candidate was exercised with the DMA core and with an
independent consumer. The latter carried a high 48-bit register address,
48-bit memory address, six USER bits, an 11-bit tag and 128-bit read data
through emitted SystemVerilog. Both native simulators passed the four endpoint
tests and 24 DMA tests. An isolated checker test held a transaction stalled and
detected a deliberate change to its payload.

| DUT regression | Positive runs | Expected checker rejections |
| --- | ---: | ---: |
| 14 configurations from the preceding checkpoint | 448 | 112 |
| Default two-channel profile with the AXI4 memory port | 32 | 8 |
| Eight-channel synchronizer-delay stress | 16 | 8 |

The shared endpoint preserved the zero-delay 16 KiB Copy measurement on both
default channel counts and on the AXI4 variant: 2,048 cycles for 2,048 data
beats in each direction, and 2,161 bus cycles from descriptor to Fence. The
eight-channel build reproduced all 14 previously measured latency distributions
at the same seed. All 256 eight-channel positive runs contributed to the merged
coverage database, which hit all 18 PDMA scenario bins.

| Channels | CDC raw / reviewed / unresolved | RDC raw / reviewed / unresolved |
| ---: | ---: | ---: |
| 2 | 66 / 66 / 0 | 1,517 / 1,517 / 0 |
| 8 | 210 / 210 / 0 | 2,369 / 2,369 / 0 |

Flattening the opaque tag and address attributes changes how the tool groups
RDC findings. Expanding the reports to bit endpoints reproduced the previous
64,486 and 105,010 source/sink pairs for two and eight channels respectively.
Separate connectivity queries confirmed zero fanout at the affected unused
sinks. The standalone register mailbox CDC run reported zero findings. These
reviews are bound to the local dependency graph. A released dependency and
lockfile require a fresh identity check.

At RTL checkpoint `beb343fe` with the local `bus_cell` sources from
`debfcf6`, all four control-budget synthesis profiles met the 1 GHz core
and bus and 500 MHz register targets. The table compares final mapped
results with the corresponding pre-extraction profile and technology inputs.

| Profile | Logic area change | Vectorless power change | Worst setup slack |
| --- | ---: | ---: | ---: |
| 1 channel, 32-bit memory | +0.061% | -0.369% | 0 ps |
| 2 channels, 64-bit memory | -0.340% | -0.651% | 0 ps |
| 3 channels, 128-bit memory | +0.009% | +0.072% | 0 ps |
| 8 channels, 64-bit memory | +0.006% | +0.179% | 0 ps |

Each profile retained the same number of sequential cells as its baseline.
The restored mapped databases passed the memory qualification and tightened-
clock rejection checks. Power estimates use default activity. The RAM leaf
models boundary loading only. Physical SRAM and routed timing remain open.

## 2026-11-19 core timing follow-up

Each write-one action now takes its pulse directly from the decoded channel
register. The Copy window selects a forwarding candidate from the returned row
and gates its transfer with the existing stop/valid handshake. Queue depths,
clock periods and pipeline cuts are unchanged.

Both native backends passed all 27 tests. A differential simulation compared
the previous and revised channel register modules on identical inputs across
114,688 combinations of address, access width, write strobe and lifecycle
controls. All response, state and action outputs matched. The admin reset
still fired on valid writes while work-register writes were blocked.

| Channels | CDC raw / reviewed / unresolved | RDC raw / reviewed / unresolved |
| --- | --- | --- |
| 2 | 66 / 66 / 0 | 1805 / 1805 / 0 |
| 8 | 210 / 210 / 0 | 2819 / 2819 / 0 |

The new RDC reports remove 358 and 1,352 source-to-sink paths respectively.
Comparison of the native endpoint and reset fields found no added paths.
Fresh connectivity queries found zero endpoint fanout on each affected sink
and confirmed that the selected channel and owner registers still have consumers.
All seven source-bound review tests passed, including the stale-identity and
missing-sink rejections.

At 128-bit memory width, the original testbench could not generate a Copy
starting on lane 15. The random task and its alignment coverage now use the
configured beat width. The last-lane scenario checks the allocated addresses
and the copied bytes with the source and destination taking turns on that lane.
At 1024 bits it reaches lane 127. Error tests span the injected address after
the page boundary, and fault-replay tests change only the bytes retained by
the failed write. Delaying the Fence write address by the Fence64 beat count plus
two cycles exercises W-before-AW even with a payload capacity of 256 beats.

A separate page-aligned 2KiB Copy on the 64-bit port produced one 256-beat
read and one 256-beat write. Both directions sustained eight bytes per cycle
within that burst. The scoreboard observed the Fence and verified destination
bytes and guard bytes. This single-burst observation does not measure the gap
between consecutive 256-beat bursts.

The default eight-channel build passed 32 scenarios at eight seeds each. All
256 positive runs contributed to the merged coverage database. The PDMA scenario
group hit 18/18 bins, and eight independent checker mutations were rejected.
The separate synchronizer-delay build passed 16 scenarios and rejected eight
mutations. At the matched default two- and eight-channel settings, the 16KiB
zero-delay Copy retained 2,048 beats in 2,048 cycles per direction and 2,161
cycles from descriptor to Fence. The eight-channel timing probe measured 4.18ns
from core issue to endpoint and 4.82ns from return FIFO to core.

Across the default profiles for channel counts 1 through 8 and the narrow
one-channel and wide three-channel profiles, the final testbench passed 408
positive runs and rejected 80 checker mutations. This total includes the 256
eight-channel runs above. The four limit profiles below bring the total to
448 positive runs and 112 expected rejections across 14 configurations.

Four additional profiles each passed ten Copy, lane, register, error and
fault-recovery scenarios and rejected all eight checker mutations:

| Channels | Memory width | Maximum beats per burst | Slots per channel |
| ---: | ---: | ---: | ---: |
| 3 | 256 bits | 3 | 3 |
| 2 | 512 bits | 8 | 5 |
| 1 | 1024 bits | 1 | 1 |
| 1 | 64 bits | 256 | 1 |

All four used 32-bit registers and eight read and write credits. These are
functional results; they establish no PPA or sustained-throughput guarantee
for the four profiles.

The following control-budget synthesis runs use the RTL in `9500c28c`. The
core and bus targets are 1GHz and the register target is 500MHz. Each run
passed the mapped-cell policy and the instance-scoped crossing checks.

| Profile | Worst setup slack | Mapped instances | Sequential instances | Logic cell area | Min. crossing slack | Min. RAM boundary slack |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Narrow, 1 channel | 0ps | 20,938 | 4,603 | 6,850.068 | 262.4ps | 277.6ps |
| Default, 2 channels | 0ps | 70,627 | 23,571 | 29,500.674 | 220.3ps | 65.9ps |
| 128-bit memory, 3 channels | 0ps | 69,820 | 16,688 | 24,188.609 | 249.3ps | 193.4ps |
| Default, 8 channels | 0ps | 157,302 | 40,143 | 56,966.713 | 207.1ps | 101.2ps |

The three-channel core now meets setup at the same constraints that gave
−43.2ps at `4de9cb7f`. Only the channel-register and Copy-window modules
changed in the emitted RTL for that profile. Relative to the preceding
matched runs, logic area decreased 20.12% on the three-channel profile, 3.03%
on the default two-channel profile and 0.41% on the default eight-channel
profile. It increased 1.96% on the narrow one-channel profile. All four
results are pre-layout logic estimates. The RAM model excludes intrinsic
SRAM timing, area and power.

Reopening each of the four saved databases reproduced the reported worst
slack and passed the RAM-load, hierarchy, mapped-cell and crossing checks.
Tightening the core clock in each restored database produced −100ps worst
slack and the timing gate rejected all four cases.

## 2026-11-18 configurable ownership boundaries

This candidate separates `DmaControl`, `CopyEngine` and `DmaMemoryBridge` without
adding a pipeline cut. The [configuration contract](../../docs/rtl/configuration.md)
defines independent inputs and derived geometry. RTL, VIP/checkers and
implementation use the same immutable snapshot profile.

The frozen eight-channel RTL passes all **31 scenarios at eight seeds: 248 positive
runs**, plus all eight checker mutations with their expected diagnostics. Separate
synchronizer-latency stress passes 16 positive runs and rejects the same eight
mutation classes. The native suite passes 27 tests, including directional credits,
narrow/full bus lanes, one/non-binary slot counts and Fence64 on a 32-bit port.

Fresh source-bound CDC/RDC checks pass at both required channel counts:

| Channels | CDC raw / reviewed / unresolved | RDC raw / reviewed / unresolved |
| --- | --- | --- |
| 2 | 66 / 66 / 0 | 2163 / 2163 / 0 |
| 8 | 210 / 210 / 0 | 4171 / 4171 / 0 |

All seven native review-gate tests pass, including rejection of stale input
identity, incorrect/missing endpoints and invalid grouping. The new source
inventory is independent of checkout/run location while retaining native compiler
options, source contents, lockfiles and package-owned resources. Snapshot byte
checks remain separate; relocation is not permission to reuse different RTL.

The 248-run coverage merge preserves every input and adds no exclusions. The
declared PDMA scenario group covers 18/18 bins. Selected module line/condition/
branch coverage is:

| Module | Line | Condition | Branch |
| --- | ---: | ---: | ---: |
| CopyEngine | 89.74% | 74.45% | 81.94% |
| CopyWindow | 97.73% | 83.06% | 97.44% |
| CopyReadEndpoint | 100% | 81.82% | 100% |
| CopyWriteEndpoint | 100% | 81.97% | 100% |

This finite scenario group is not exhaustive architecture coverage. Raw reports
retain VIP coverage, unexercised protocol-error paths and reserved bits; neither
the scenario score nor module line coverage claims full parameter-space coverage.

At the unchanged default 64-bit memory profile, aligned 16KiB Copy still transfers
2048 read beats and 2048 write beats in 2048 cycles per direction, with zero payload
bubbles. Descriptor-to-Fence latency remains 2161 bus cycles. The internal observer
also retains the previous 4.18ns issue-to-endpoint and 4.82ns receipt-to-core values;
the arbitration-to-issue register path remains two core cycles.

The final functional matrix passes **391 positive runs**, with eight checker
mutations rejected in each of its ten configurations:

| Profile | Positive runs | Scope |
| --- | ---: | --- |
| Default, 1 channel | 6 | Copy, random traffic, reset, ring wrap and registers |
| Default, 2 channels | 31 | Full scenario suite |
| Default, 3..7 channels, each | 12 | Count boundaries and independent peer lifecycle |
| Default, 8 channels | 248 | Full suite, eight seeds |
| 3 channels, 64-bit registers / 128-bit memory | 26 | Three slots, read/write credits 2/3, FIFO depths 4/4 |
| 1 channel, 32-bit memory | 20 | Three beats, one slot, read/write credits 1/2, FIFO depths 4/4 |

The first narrow-profile implementation preparation rejected FIFO depth two:
the pinned cell's constraint contract requires at least four. The resolver now
rejects that input before tool launch. The supported narrow profile was rebuilt
and all 20 scenarios plus eight negatives rerun; the earlier depth-two simulation
does not qualify a supported integration. Six resolver tests pass, and the native
implementation-profile checks reject 27 invalid configurations and six invalid
channel counts while accepting every count in 1..8. Widths 256/512/1024 and the
256-beat boundary have elaboration evidence only, not functional or PPA closure.

Genus control-budget synthesis of checkpoint `4de9cb7f` met setup for three configurations. Core/bus
remain at 1GHz, registers at 500MHz, with no ULVT and no relaxed crossing budgets:

| Profile | Worst setup slack | Mapped instances | Sequential instances | Logic cell area (library units) | Minimum crossing slack | Minimum RAM boundary slack |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Default, 2 channels | 0ps | 80,292 | 23,571 | 30,423.749 | 224.9ps | 75.6ps |
| Default, 8 channels | 0ps | 158,771 | 39,913 | 57,202.532 | 199.7ps | 102.2ps |
| Narrow, 1 channel | 0ps | 20,360 | 4,604 | 6,718.685 | 262.3ps | 223.2ps |

Each passes eight crossing groups, four held-payload checks and eight local
synchronizer chains; minimum local-chain slack is 820.6ps. At matched default
two-channel settings and technology inputs, logic area increases **2.01%** from
29,824.451. Throughput and command latency remain unchanged; this is not a claim
of cost-free parameterization. The narrow profile has different resources and is
not a like-for-like area improvement over that baseline.

At eight channels, logic area decreased **14.26%** from 66,717.573 under the
matched constraints. Both default-profile restored databases passed the RAM, load,
boundary and hierarchy audits and rejected the tightened core clock.

The three-channel profile with 64-bit registers and a 128-bit memory port missed
core setup by **43.2ps**. Its bus and register clock groups met setup, and all
mapped crossing checks passed. In 18 of the 20 worst paths the register request
decode fed the core-side memory-request FIFO. The other two paths ran from
event-ring capacity to channel fatal state.
Physical SRAM area, power and intrinsic timing remain outside
the control-budget model. Zero worst slack provides no extra timing margin.

## 2026-11-16 implemented microarchitecture and timing observations

The [microarchitecture](../../docs/rtl/microarchitecture.md) maps the current RTL's
owners, arbitration, FSMs, pipeline cuts and lifecycle timing. The separate
[performance report](../../docs/rtl/performance.md) defines and records payload,
command/batch and internal-boundary measurements.

Fresh 2/8-channel builds passed 16 runs in total: five timing scenarios and one
observer-disabled case per configuration, two aggregate multichannel runs, and
write-fault/multichannel-reset runs checking observer custody. The ten original
throughput observations exactly match the observer-free baseline. Production RTL,
constraints and instance hierarchy did not change. No synthesis or CDC/RDC rerun
is claimed for this documentation/observation change. Raw logs and private tool
configuration remain outside tracked content.


## 2026-11-16 multichannel closure

The normal two-channel mapped diagnostic reports roughly −344ps worst setup
slack before optimization. A separate register-to-register query also reports
−344ps from a command-ring consumer to request-FIFO address storage; this is not
solely a reset-input path. Full baseline optimization completed with −186.3ps
worst setup slack, failing the 1GHz target; library and crossing-budget checks
passed. The timing-cut version, before the later decode correction, subsequently
reached 0ps with all implementation gates passing. That is diagnostic evidence,
not qualification of the final source.

The execution pipeline registers the arbitration grant and retains each channel's current
control-request address before issue. Event publication has an explicit address
preparation phase. No clock, crossing budget, library policy or external protocol
was relaxed. Both native compiler backends pass 21/21 tests; the local 64-byte
Copy fixture retains its 10/12 bus-cycle results without/with backpressure. The
Fence resume fixture now waits within its existing request timeout instead of
assuming immediate arbitration, retaining every target/value/width/context check.

Decode review also reproduced malformed Fence acceptance: an invalid width
latched CommandRead fatal but still advanced the consumer. Acceptance and fatal
handling now share one validity predicate. Native tests also reject nonzero
Copy/Fence direct gaps and inactive union bytes before consumption, execution or
event publication. The unsupported-command scenario now constructs a valid Trap
record instead of changing the opcode on a Copy body.

Fresh two-channel regression passes 62 positive runs and rejects all eight checker
mutations. Long-copy read/write throughput remains 8 B/bus cycle with zero payload
bubbles. At matched settings, short/long descriptor-to-Fence latency increases
from 120/2160 to 121/2161 bus cycles; the extra admission register is visible at
command boundaries, not repeated for every payload burst.

Fresh source-bound gates accept CDC 66/66 and RDC 2163/2163, with zero unresolved
findings. The changed two-channel tag slices are checked against exact disabled
FIFO data-match pins: they have no endpoints and their flat traversal contains
only the queried input pin. The named unused arbitration intermediate has zero
fanout; live chosen/owner nets remain connected. The old source binding is rejected.
The final eight-channel regression passes all 248 positive runs and rejects eight
checker mutations. Its fresh CDC/RDC gates accept 210/210 and 4171/4171 findings,
with zero unresolved items; all 650 cited disabled FIFO inputs and RAM collision
nodes have no downstream endpoints. These remain path-specific reviews.
The full coverage merge preserves all 248 source runs: PDMA scenario bins 18/18,
top-level line 2596/2809 (92.42%), condition 1975/2983 (66.21%), branch 1240/1552
(79.90%) and toggle 87707/907796 (9.66%). No metric exclusions were added.

The retained matrix is complete: 31 positive runs at one channel, 62 at two,
18 each at three through seven, and 248 at eight: **431 positive runs**. Each
configuration rejects the eight distinct checker mutations; supplemental batches
repeat some negative controls and do not add new mutation classes. Eight-channel
synchronizer-latency stress adds 18 positive runs and eight rejected mutations.
All seven native review-gate checks pass on the final eight-channel source.

Fresh final-source control-budget mapping and restored-database audits pass at
both required implementation configurations:

| Configuration | Worst setup slack | Mapped instances | Sequential instances | Logic cell area (library units) | Minimum crossing slack | Minimum RAM boundary slack |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 2 channels | 0ps | 73,196 | 23,575 | 29,824.451 | 223.4ps | 49.4ps |
| 8 channels | 0ps | 175,196 | 40,147 | 66,717.573 | 191.8ps | 44.7ps |

Both use core/bus at 1GHz and registers at 500MHz, with no ULVT. Each mapped run
checks eight crossing groups, four held-payload paths and eight local synchronizer
chains; minimum local synchronizer slack is 820.6ps in both configurations.
Restoring each database passes the RAM/load/boundary and hierarchy audits;
tightening the core clock is correctly rejected. No clock, crossing budget or
reset constraint was weakened to obtain these results.

The instance totals include one opaque accounting RAM leaf; its physical area,
power and intrinsic timing are excluded. FIFO storage remains synthesized logic.
Zero worst slack provides no extra margin. These are pre-layout logic and boundary
budget results, not routed timing, real-SRAM, reset recovery/removal, synchronizer
MTBF or workload-power signoff. Earlier RTL results below retain their own snapshot.

## 2026-11-16 multichannel coverage and synthesis diagnostics

The full eight-channel regression (31 tests × eight seeds) now has an accepted
coverage merge for the pre-cut RTL, unchanged from the checkpoint below.
Direct aggregation fails in the installed tool even with short input paths;
bounded native merges preserve all **248 original simulation identities** and
leave every input database byte unchanged. A separate 31-run comparison produces
identical direct/staged scores and metric numerators/denominators. Paths containing
spaces also pass. Native merged-test labels count intermediate batches, not the
original simulations; the provenance receipt records the latter.

A negative test mixing a two-channel run into the eight-channel design exposed
zero-exit instance-shape warnings. The merge now rejects native warnings as well
as errors; strict tool flags alone do not guarantee complete metric preservation.

| Eight-channel ordinary regression | Covered / expected | Coverage |
| --- | ---: | ---: |
| Declared PDMA scenario bins | 18 / 18 | 100% |
| Top-level line | 2588 / 2799 | 92.46% |
| Top-level condition | 1951 / 2956 | 66.00% |
| Top-level branch | 1241 / 1552 | 79.96% |
| Top-level toggle | 87346 / 906760 | 9.63% |

No metric exclusions were added. Generic VIP coverage remains in the report and
is not a PDMA feature-coverage claim. The earlier “64/64” scenario-bin statements
misread the tool's `AUTO BIN MAX` columns; those reports show 100% for the declared
scenario group, not 64 covered bins. They are corrected below and in the linked
review records. This finite covergroup is not exhaustive architecture coverage.

Both previous full synthesis runs timed out during optimization after mapping;
neither is a PPA pass. The flow now saves a source/library-bound mapped database
and critical-path report before optimization. Native fixture tests restore that
database and verify that diagnostic mode cannot claim final qualification.
The two-channel timing investigation and final eight-channel implementation
qualification remain open. Physical SRAM cost/timing remain excluded.

## 2026-11-13 multichannel checkpoint

The shared Copy/Fence implementation supports every integer channel count in 1..8.
This checkpoint is ready for source review, but **implementation qualification is
not complete**: 2/8-channel mapping is still running, and the aggregate coverage
report has not been accepted. See [ownership and lifecycle](../../docs/rtl/multichannel.md).

| Channel count | Positive DUT runs | Rejected checker mutations |
| --- | ---: | ---: |
| 1 | 31 | 8 |
| 2 | 31 | 8 |
| 3, 4, 5, 6, 7 (each) | 18 | 8 |
| 8 | 248 (31 tests, eight seeds) | 8 |

The 400 positive runs use independent task/Fence oracles, channel/context memory
permissions and per-channel lifecycle assertions. Tests cover peer progress while
owners are parked, retained write data after source changes, independent reset,
IRQ routing and post-global-reset reconfiguration. Eight-channel synchronizer
latency stress adds 18 positive runs and eight rejected mutations; five TB selftests
also pass. Native tests pass 20/20 with both compiler backends. The model's 26
page-fault tests and strict DMA Clippy check pass, including the 1..8 retention
characterization; production model behavior was not changed.

Ordinary zero-delay throughput remains 8 B/bus cycle on both read and write data
channels, with zero payload bubbles in the short, long, batch, clock-ratio and
multichannel cases. This is simulation throughput for the selected 64-bit profile;
it is not a claim that the new maximum configuration meets physical timing.

Three review findings have failing-first evidence and fixes: a new global reset
must win over an old channel-clear acknowledgement at the same edge; global reset
must invalidate all software channel configuration state; channel reconfiguration
must not modify the device notification mask. Global register operations now have
a device-level software owner, while channels retain their rings and local reset.

Fresh source-bound gates pass at 2 channels (CDC 66, RDC 2151) and 8 channels
(CDC 210, RDC 4076), with zero unresolved findings. Seven native review-gate checks
accept the exact reviewed input and reject stale identities, wrong/missing endpoints,
missing coverage, invalid grouping and wrong counts. Raw reports remain available;
review counts alone do not establish safety. No physical CDC/MTBF/reset signoff is
claimed.

The installed coverage tool fails while merging the complete 248-run input set
(`URG-LTFF`), including with explicit 64-bit execution. The singled-out database
loads successfully by itself. The complete input set has not been reduced or
reported as a successful merge. Investigation of merge behavior, final mapped
results and remaining physical-budget checks are the next work items. SRAM
area/power and intrinsic timing remain excluded from control-budget synthesis.


## Reusable-cell boundary cleanup (2026-11-12)

Testbench manifest SHA-256:
`0bc3503373ff97828293b02efd259063022a491ef193fcaffe4d8f1242e91ded`.
Passive checker names now belong to `common_cell`; DMA still owns the bindings.
Library documentation and constraint examples no longer prescribe DMA usage.

- Mailbox and FIFO binding qualifications each pass their positive case and reject
  all four injected violations with the expected diagnostics.
- Focused random-clock regression passes aligned/long Copy, read/write PageFault,
  channel reset and DMA reset at seed 11, and rejects all eight checker mutations.
- All nine package-resource tests pass. The 95 generated hardware declarations
  match the previous checkpoint; executable package constraint Tcl is unchanged.
- Fresh native CDC/RDC field comparisons are identical to the previous checkpoint.
  The stale review is rejected before rebinding. Final checks report 40/40/0 CDC
  and 1363/1363/0 RDC raw/reviewed/unresolved findings, without changing review rules.

This is focused qualification of naming/documentation changes. The complete
regression and synthesis results below retain their original input identities;
no new synthesis or physical-signoff result is claimed by this cleanup.

## Ownership and package-flow cleanup (2026-11-12)

Final testbench manifest SHA-256:
`3b383f6a9906f525d3b0bb11aefbb2e8f008d96256dd1bd3944a1c14a1bdeacb`.
See the [organization review](../../docs/rtl/organization-review.md) for findings,
responsibilities and the failing-before smoke correction.

- Target and random clocks each pass all 24 DUT tests at seeds 11/17; the separately
  instrumented latency snapshot passes all 24 at seeds 23/31. Each final batch
  rejects all eight checker mutations: **144 positive runs, 294 scenarios,
  318 terminal checks and 219,925 checked bytes**.
- All 17 DMA and 10 common-cell native tests pass with CC and Cranelift. The five
  TB selftests pass at seeds 11/17. Resource transport has nine passing tests;
  profile validation rejects 16 invalid configurations. Tool-cache integrity,
  log failure detection, runner failure aggregation and process cleanup tests pass.
- All four generated outputs are current. Six generator CLI/oracle-preparation
  tests, C layout checking and the native RAL and Rust-codec/SV oracles pass.
- The retained standalone SV smoke failed first on the obsolete one-outstanding
  reset assertion. Its final Copy/Fence, drain and post-reset traffic checks pass.
  Mailbox and FIFO binding qualifications each pass their positive case and four
  corruption/custody negatives.
- Native CDC/RDC fields are identical to the previous reviewed checkpoint: 40 and
  1363 findings, all explicitly reviewed, zero unresolved. The old identity was
  rejected before rebinding; all seven review-policy tests pass. Static sensitivity
  tests and the current register-mailbox formal boundary also pass.
- Fresh mapped integration passes instance isolation, wrong-depth, missing-path,
  impossible-budget and masked-path checks. The full mapping passes the original
  frequency targets with **0ps worst setup slack**, no ULVT, 74,120 instances and
  302 references. Cell area remains 32,267.907 in library units; all 40 synchronizer
  FFs are preserved. Eight crossing groups, four payload checks and eight local
  chains pass, with minimum crossing/local slack 211.3ps/820.6ps. Tightening the
  restored mapping's core clock is correctly rejected.

Only the 48 ordinary random-clock positive runs enter the final coverage merge.
The declared scenario group remains at 100%; module line/condition/branch coverage and
the zero-delay results are identical to the burst-window checkpoint below. Long
aligned payload remains 8B/bus-cycle with no gaps and 2160 descriptor-to-Fence
cycles; short, batched and half-core results remain 120, 519 and 2200 cycles.
There are no new metric exclusions or weakened timeout/diagnostic gates.

This qualifies the refactored organization and flows for the same minimal profile.
It does not add physical routing, hold/reset recovery/removal, MTBF, workload-power
or full DMA feature signoff.

## Burst-window qualification (2026-11-12)

Current testbench manifest SHA-256:
`648510316c892f13eab824bca945e6ae3b9e2a4d5d4f9852af6f25cc9168cd34`.
The production RTL and implementation inputs are bound by the current
[`dma-copy-review.tcl`](../../impl/dma/reviews/copy.tcl).
The simulation-only synchronizer-latency build has a separate manifest and cannot
be used by the synthesis/static flows.

All 24 DUT tests pass at target clocks and randomized asynchronous clocks, each
with seeds 11 and 17. The same 24 tests pass with independently injected 0/1-cycle
synchronizer delay at seeds 23 and 31. Together: **144 positive runs, 294 scenarios,
318 terminal checks and 219,925 checked bytes**. Throughput cases explicitly use
their zero-delay clock profile, including a half-core variant, in every batch;
other scenarios use the selected target/random clocks.
All three final batches also reject all eight mutations with their intended fatal
diagnostics and finish successfully; no timeout or launcher failure counts as a
correct rejection.

The final error checker permits only zero or the whole first page fragment in
the read-error scenario; an ordered write error must report the exact prefix.
It checks reported bytes and does not require an unchanged suffix. Native window
tests control the error/receipt ordering and verify the exact frozen snapshot.
The eighth checker mutation reports an impossible partial-fragment prefix.

One intermediate regression aggregation was interrupted by editing its live
shell script. Its logs remain separate and it is not an aggregate pass. The
launcher now parses its complete body before execution; the current final runs
use the stable launcher. Runner fixtures verify parallel overlap, eight negative
diagnostics, timeout rejection and cleanup of resistant descendants.

Coverage below merges only the **48 ordinary random-profile positive runs**.
It includes no injected RTL, negative tests or new exclusions. The scenario
covergroup reaches 100% of its declared 64 bins; this is not exhaustive feature,
parameter or protocol-error coverage.

| RTL module | Line | Condition | Branch |
| --- | ---: | ---: | ---: |
| DmaCopy | 100.00% | 86.21% | 100.00% |
| CopyEngine | 88.64% | 77.14% | 76.81% |
| CopyWindow | 97.20% | 81.95% | 95.16% |
| CopyMemoryEndpoint | 100.00% | 84.21% | 100.00% |
| CopyReadEndpoint | 100.00% | 80.70% | 100.00% |
| CopyWriteEndpoint | 100.00% | 83.12% | 100.00% |

Seventeen DMA native tests pass with both CC and Cranelift; ten common-cell tests
pass with both backends. These local tests are not merged into UVM coverage.
The W-before-AW fault case confirms actual data completion before its address
handshake and rejects premature Fence effects. Reset scenarios retain every
accepted write until its response, including multiple outstanding writes.
Performance, static review, constraints and mapping limits are recorded in the
[throughput review](../../docs/rtl/throughput-review.md).

## Testbench lifecycle cleanup (2026-11-11)

Testbench manifest SHA-256:
`9ec97793f8a1176f380b86821a6ac4aea012377a6417acd74063e7e6d42e4c5e`.
One fresh native build passes all **19 DUT tests x 8 random seeds** and all
**19 DUT tests with fixed clocks at seed 7**: **171 positive runs,
369 scenarios, 405 terminal checks and 32,045 checked bytes**.
Both batches reject all seven checker mutations with their intended diagnostics.
No positive DUT run reports a UVM error/fatal or assertion failure.

The ordinary DUT runs instantiate no clock-period selftest and log no
`CLOCK_CHECK` activity. Clock/reset-stimulus qualification is an explicit TB suite.
All **5 TB tests x 8 random seeds** pass; each also passes with fixed clocks in the
focused qualification. They test clock periods/reset edges, IRQ wait isolation,
timeout receiver cleanup, concurrent waits and reset-thread isolation. These
minimal fixtures do not exercise DMA task flows or contribute DUT coverage.

Before the fix, real native runs showed `IRQ_WAIT_SCOPE` after successful and
timed-out waits, and `RESET_WAIT_SCOPE` after reset: each operation killed an
unrelated caller-owned thread. Ordinary Copy and concurrent waits passed on that
same baseline. The corrected implementation preserves those threads and prevents
a timed-out receiver from consuming a later notification.

The parallel runner distinguishes DUT and TB suites, rejects unknown selection,
and excludes TB runs from DUT coverage. Runner tests also retain cancellation,
child-process teardown, timeout rejection and exact negative-diagnostic checks.
The coverage merge uses the build plus all 152 positive random DUT runs, excluding
negative and TB selftest databases. Native summary generation succeeds:

| RTL module | Line | Condition | Branch |
| --- | ---: | ---: | ---: |
| DmaCopy | 100.00% | 86.21% | 100.00% |
| CopyEngine | 93.09% | 78.07% | 85.90% |
| CopyMemoryEndpoint | 98.70% | 81.45% | 90.32% |

DUT RTL, AXI protocol checks and DUT invariant assertions are unchanged. This
qualifies the testbench lifecycle cleanup, not a new hardware feature, physical
signoff or measured wall-clock speedup. Raw logs and tool/deployment details stay
outside version control.


## UVM RAL qualification (2026-11-09)

Final testbench manifest SHA-256:
`2dcb7a6b8abf293c938cbf642d1a0ff07aa44a82bee53518ba0658851bfeb874`.
All **19 tests x 8 random seeds**, plus all **19 fixed-clock tests at seed 29**,
pass against this single fresh build: **171 positive runs, 369 scenarios,
405 terminal checks and 32,238 checked bytes**. Each batch also rejects all 7
checker mutations with the intended diagnostics. No positive run has a UVM
error/fatal or assertion failure. The external run watchdog is 300 seconds;
software polling and hardware reset/fault checks were not relaxed.

The new RAL scenario round-trips a 64-bit ring base through 32-bit AXI4-Lite, checks
that an unmapped read returns UVM_NOT_OK, restores configuration and completes
Copy/Fence. It first performs a real channel reset because disabling an already
configured channel does not unfreeze its ring configuration.

Separate real-UVM metadata tests cover 1/3 channels with 4/8-byte maps and 1020
channels across an aperture-alignment boundary, including relocation, fields,
access and reset metadata. A custom-schema oracle verifies valid zero parameters
and a source parameter named bus_bytes. Seven generator tests, one CLI test,
clippy, formatting and generated-output checks pass.

The initial RAL matrix exposed an existing directed write-fault fixture
assumption: one allocation allowed only 40 bytes before a page boundary, although
the test mutated all 64 source bytes. The final fixture aligns its 64-byte range
to 64 bytes so the full-source scratch-retention assertion is valid; no data
assertion was removed. General random/unaligned/page-crossing Copy tests remain.
The entire matrix was rerun after this correction.

Coverage summary uses all 152 positive random runs, with no metric/bin exclusions:

| RTL module | Line | Condition | Branch |
| --- | ---: | ---: | ---: |
| DmaCopy | 100.00% | 86.21% | 100.00% |
| CopyEngine | 93.09% | 78.07% | 85.90% |
| CopyMemoryEndpoint | 98.70% | 81.45% | 90.32% |

The scenario covergroup reaches 100% of its declared bins. Detailed report
generation crashes for this input set, including with 64-bit mode. Summary output
with the identical complete inputs succeeds. The flow uses text summaries and
retains raw databases; detailed report generation remains a tool limitation.
The executable tool selection was checked privately; no deployment paths are
included here. DUT RTL is unchanged, so this is register-model/verification
qualification, not a new synthesis or physical signoff result.

## Pre-RAL qualification (2026-11-09)

This checkpoint predates the generated UVM register-model migration. Its hardware
results remain useful history; it does not qualify the new register transport.

Testbench manifest SHA-256:
`6c43a423b3b7e68ac9cbe9d757740f6bb88e11eebed0adaae505b81283353547`.
One fresh build is shared by isolated test/seed runs; executable integrity is
checked before each launch. Raw logs and tool reports remain private.

- All **18 tests x 8 random seeds** pass: seeds 1, 7, 19, 41, 97, 211, 503, 997.
- All **18 tests** pass under the fixed-clock profile with seed **29**.
- Together these are **162 positive runs, 360 scenarios, 396 terminal checks**
  and **32,779 checked payload bytes**. No positive run has a UVM error/fatal
  or assertion failure.
- Both batches reject all **7 checker mutations** with their intended diagnostic.
  Early Fence publication through the IRQ error path and understated progress
  were incorrectly accepted before the checker fixes; both are now detected.
- The explicit event-boundary test checks a split error-event write, decoded
  identity/code/progress, exactly-once consumption and the untouched next slot.
- Runner fixtures cover parallel overlap, fixed-clock forwarding, input rejection,
  aggregate failure and child cleanup. A fatal message followed by a timeout is
  now a failed run, not an expected rejection; all real negative runs exited
  normally. Shell syntax, C11 layout checks and generated-record freshness pass.

The random-profile coverage merge includes all 144 positive runs, excluding
negative tests. The scenario covergroup reaches **100% of its declared bins**,
including actual allocation alignment and event-page crossing. This does not
mean exhaustive architecture coverage.

| RTL module | Line | Condition | Branch |
| --- | ---: | ---: | ---: |
| DmaCopy | 100.00% | 86.21% | 100.00% |
| CopyEngine | 93.09% | 78.07% | 85.90% |
| CopyMemoryEndpoint | 98.70% | 81.45% | 90.32% |

Combined HTML/text report generation crashed in the installed coverage tool.
The same complete input set succeeds with text output; the automated flow now
uses text reports without filtering metrics or adding exclusions.

The fixed profile has **33 successful Copy/Fence completions and 3,908 bytes**.
Submission-to-observation latency is **1.710 us minimum, 36.021 us weighted mean
and 103.160 us maximum**. This includes polling, injected delay and fault recovery;
it is not a throughput benchmark. Independent test randomization and allocation
placement differ from the earlier combined suite, so these cohorts do not form
a controlled performance comparison.

No DUT RTL changed in this cleanup. Native and synthesis evidence below remains
the earlier hardware baseline; those runs were not repeated. This qualification
is still limited to one-channel Linear Copy/Fence32/64, not other commands,
multichannel scheduling or physical CDC/RDC signoff.

## Independent-test checkpoint (2026-11-06)

All 17 independently selected tests have passing seed-1 results. The first
four-way run passed 16 tests and exposed the write-fault oracle's implicit
alignment assumption. That directed test mutates the source after a retained
burst read; its buffers now explicitly request bus-word alignment. All three
affected read/write/Fence fault tests were rebuilt and rerun successfully.
The manifests differ only in `tests/dut/fault.svh`:

- Initial manifest: `bcbb507ff7ac3c65a964c3241c304b921559b0cc8b43eb83c4f644aa660b6e6c`.
- Final manifest: `de2284e7d6c9c376b5aa61e835fe950629df045413472b3cf9b287bff698d75c`.

Five checker mutations are rejected with their required diagnostics. Runner
fixtures verify parallel overlap, aggregate failure, exact test markers, stale
output rejection, positive-only coverage inputs and child-process cleanup on
cancellation. Actual execution also caught and fixed the older Bash empty-array
behavior in the runner. Shell syntax, C11 layout checks and flow selftests pass.

The schema-backed SV generator has four passing Rust tests, reproducible output
and a simulator oracle comparing complete Copy/Fence byte images and Event
decoding against independent Rust codecs. The allocator dependency patch has
three failing-before scenarios and four passing-after scenarios; external
checkouts remain unchanged.

This is a pause checkpoint, not a new full coverage or performance qualification.
The complete multi-seed matrix and coverage merge have not been repeated after
the final ownership changes. RTL is unchanged from the native/synthesis baseline
described below.

## Earlier combined-suite baseline

The following measurements describe the earlier combined suite, before the
test split. They are retained for provenance rather than copied to the new runs.

Validated on 2026-11-06 after the testbench refactor and minimal Fence extension.
The sorted testbench input manifest has SHA-256
`47096cfb8cee0634e096a0214e858c286fbef71b8b135cc5ea0a12b990b5801f`.
RTL and testbench source manifests, complete logs, coverage databases and
implementation reports are retained with the local run artifacts.

## Observed results

- Random clock profiles: seeds **1, 7, 19, 41, 97, 211, 503, 997** pass.
- Fixed clock profile: seed **29** passes with `+clock_mode=fixed`.
- Each run completes 39 scenarios: **351 scenarios**, **387 terminal task checks**
  and **32,989 completed-task payload bytes** across all nine runs.
- All positive runs have zero UVM errors/fatals and no assertion failures.
- Five negative tests fail with the intended diagnostic: payload corruption
  (`TASK_DATA`), wrong and unknown identity (`TASK_IDENTITY`), omitted Fence
  (`TASK_TIMEOUT`), and duplicate terminal result (`TASK_DUPLICATE`).
- Native Veryl tests pass **13/13** with CC and **13/13** with Cranelift.
  New Fence tests cover scalar widths, lane guards, ordering behind a delayed
  Copy receipt, fault/resume, permanent write error, reset drain and invalid
  alignment/range. Failing-first Fence and word-strobe proofs were captured.
- The independent SV smoke, C11 contract-layout checks, shell flow selftest and
  mapped synthesis pass.

Successful flows poll a real Fence marker, explicitly check the task result and
memory, then drain reset before freeing their ring/payload resources. Software
reset remains in the scenario. Only power-on reset uses UVM `reset_phase`.
Three independently configured jarvisuk clock groups pass period and synchronous
reset-release checks. Handler and checker instances are channel-specific; the
single implemented channel uses platform vector 17.

## Coverage and performance

The scenario covergroup reaches **100% of its declared bins** for outcomes,
length classes, alignment, page-boundary cases and Fence width. The merged
coverage report includes the eight random-profile positive runs only, excluding
negative tests. This is not exhaustive architectural coverage.

| RTL module | Line | Condition | Branch |
| --- | ---: | ---: | ---: |
| DmaCopy | 100.00% | 86.21% | 100.00% |
| CopyEngine | 92.55% | 77.54% | 84.62% |
| CopyMemoryEndpoint | 98.70% | 81.45% | 90.32% |

Local native tests and this scenario suite have different purposes; native
coverage is not merged into these simulator percentages. Protocol-error paths,
unexercised guards and constant-width/profile bits remain visible in the report.
No exclusions were added to improve the score.

The fixed profile records 33 successful Copy/Fence completions and 3,576 bytes.
Submission-to-observation latency is **1.700 us minimum, 26.751 us mean and
100.360 us maximum**. It includes software polling, asynchronous clocks, injected
delays and recovery cases. These mixed small scenarios are a latency diagnostic,
not a peak-throughput benchmark. The passive subscriber reports byte counts and
latency without owning task resources or affecting stimulus.

This remains a one-channel Linear Copy/Fence32/64 RTL profile. The organization
supports channel-specific verification ownership, but does not establish
multichannel, other-opcode or analog CDC/RDC signoff. See
[requirements](requirements.md) for scenario mapping and
[dependencies](dependencies.md) for the platform/library boundaries.

## Future scope

Concurrent task/result routing and additional DUT features need their own
scenarios; the current software flow intentionally handles one task per channel
at a time. SV record and UVM register generation now use the published schema
backends; the older contract-local generator checkpoints above are historical.
