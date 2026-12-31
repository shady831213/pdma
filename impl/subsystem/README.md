# Managed reference implementation checks

The [reference top](../../integration/subsystem/managed_reference.veryl) contains
two channels, two Functions, four 32-bit register interfaces and 64-bit AXI4.
These checks cover the complete hardware between those interfaces, including
access control, publication, reset coordination and the DMA. The CPU, its RAM,
external interconnect and interrupt delivery are outside the measured boundary.

## Reproduce a profile

Use the [common tool environment](../../tools/rtl-flow/flows.md) and a new
output directory for each command. From the repository root, run the following
for three context entries. Repeat with `contexts=0` for the no-table design.
Set `PDMA_SYNTH_TIMEOUT` in seconds to cover a complete mapping and
optimization run. The reference runs exceeded the default 30 minutes.

```sh
contexts=3
base="$PDMA_RUN_ROOT/reference-$contexts"
bash impl/subsystem/flow/snapshot.sh "$base" "$contexts"
tclsh impl/subsystem/tests/profile.test.tcl "$base" "$contexts"
bash impl/subsystem/flow/run.sh "$base" "$base-cdc" cdc
bash impl/subsystem/flow/run.sh "$base" "$base-rdc" rdc
PDMA_SYNTH_TIMEOUT="${PDMA_SYNTH_TIMEOUT:-28800}" \
    bash impl/subsystem/flow/run.sh "$base" "$base-synthesis" synthesis
```

Run the checks independently. A raw static check returns a nonzero status for
open findings. Inspect the endpoints before selecting a source-bound review.
Changing the context count changes the design, including which Function inputs
have consumers. The no-table results cannot qualify a populated table.

## Recheck reviewed crossings

The checked-in policies cover exactly 0 and 3 context entries. To check an
unchanged snapshot against the policy for that configuration, run

```sh
for check in cdc rdc; do
    PDMA_STATIC_REVIEW="$PWD/impl/subsystem/reviews/reference-$contexts.tcl" \
        bash impl/subsystem/flow/run.sh "$base" "$base-$check-reviewed" "$check"
done
```

Inspect `finding-counts.txt` and the raw, reviewed and unresolved reports.
The gate requires exact source, constraint, analysis and tool identities.
Each reconvergence rule names the destination and synchronized sources.
Only identical unconnected, unclocked sinks can group multiple reset paths,
with an exact match count. When the design changes, check connectivity again.
For each channel, trace all 768 unused descriptor bits at the fetch mux and
compare them with the live head and both stored descriptors. Check the
Function inputs independently with and without a context table.
Regenerate a policy only after reviewing the endpoints.

## Reference checks, 2026-12-30

| Context entries | CDC findings reviewed | RDC findings reviewed | Unresolved |
| ---: | ---: | ---: | ---: |
| 0 | 66 | 2,993 | 0 |
| 3 | 65 | 3,195 | 0 |

Both checks used the frozen implementation profile and the matching
[`reference-0`](reviews/reference-0.tcl) or [`reference-3`](reviews/reference-3.tcl)
policy. The per-bit connectivity checks included live descriptor consumers
as positive controls. Replaying the three-entry review with a stale identity,
a mismatched path, an omitted finding, a wrong group, a wrong count or a
missing sink failed in each case. Counts describe this elaboration only.

The [board dimensions](profiles/reference.json) feed the DMA configuration
resolver. The [profile](profiles/reference.tcl) reuses the split DMA's port
widths, clock periods, RAM and transport crossings. It places those instances
under `system/dma`, adapts the exposed ports and adds both management ports,
the three publication handshakes and the two stop handshakes. The snapshot
freezes the expanded profile and IP resources. Neither implementation adapter
loads the working copy of a package to interpret a saved snapshot.

### Mapped reference results

The reference top met the 1 GHz core and memory targets and the 500 MHz
Work and Admin targets. The initial map and final optimization used the
same constraints. Both profiles used the control-budget RAM model.

| Context entries | Initial setup (ps) | Final setup (ps) | Minimum crossing slack (ps) | Logic area (µm²) |
| ---: | ---: | ---: | ---: | ---: |
| 0 | −26 | 0.0 | 194.4 | 45,545.619 |
| 3 | −12 | 0.0 | 197.4 | 47,383.142 |

Each profile checked 34 directed crossings, 15 held payloads and 34
local synchronizer paths. The response FIFO had the least crossing
slack against the 0.5 ns budget. The minimum local stage slack was
820.6 ps in both profiles. Rebuilding with common cell 0.6.0 and generic
tech cell 0.4.0 reproduced these results from 0.5.0 and 0.3.0 respectively.
The three-entry configuration adds about 4.0% mapped logic area under
these constraints. Zero setup slack leaves no measured headroom.

For a matched baseline, we also mapped standalone `ManagedDma` with
the reference board's two channels, 32-bit Work and Admin ports, 64-bit
AXI4 memory port and atomics disabled. All three builds used identical
DMA parameters, clock targets, technology inputs and RAM loads. The
standalone design met setup with 0.0 ps worst slack and occupied
44,215.308 µm². Relative to this baseline the complete reference top
added 3.01% without a context table and 7.16% with three entries.
These are whole-design differences after optimization. The external
CPU and platform interconnect are outside all three measurements.

## What to check

* Work and Admin have independent 2 ns clocks. Core and memory each have a
  separate 1 ns clock. The four resets assert together and release locally.
  All 1,368 boundary bits must be assigned to their owning domain.
* Each publication retains data until its destination acknowledges it. Time
  the held payload and request toward the consumer, and the acknowledgement
  toward the producer. A stop crosses from the shared core latch to each
  register domain. The local response can rise only after both ports drain.
  The two return levels stay asserted until reset, so different arrival times
  can delay the final acknowledgement without creating an early one.
* Cross-domain budgets are 0.5 ns. Verify the actual mapped paths, preserved
  synchronizer stages and local stage timing. Physical skew, placement and
  metastability targets still require platform signoff.
* The default [control-budget model](../../docs/rtl/memory-budget.md) binds
  the single 16 × 512 Copy buffer to a RAM placeholder. The estimate excludes
  the macro's area, power and intrinsic timing.
