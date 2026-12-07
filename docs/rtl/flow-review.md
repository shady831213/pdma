# DMA flow review

The review covers the model and contract generators, RTL configuration and
snapshot, simulation and regression runners, coverage merge and review, synthesis,
and clock/reset crossing checks at `5d7b6673d0f36ee4ede1a900a6bb0fd3b7346c00`.
The table pairs each reproduced failure at that checkpoint with its current
acceptance check.

## Flow corrections

| Entry | Regression condition | Required outcome |
| --- | --- | --- |
| [Synthesis outputs](../../tools/rtl-flow/implementation/genus.sh) | The tool exits successfully with a completion marker but omits a required report or writes an empty checkpoint. | The adapter names the missing or empty output and records failure for the selected stage. |
| [Snapshot transport](../../tools/rtl-flow/snapshot_sources.py) | Move the snapshot and remove its former directory. Repeat with an older absolute file list. | Each tool reads the verified local HDL in compilation order. A missing or altered file fails. |
| [Coverage report origin](../../verification/dma/coverage/report/report_sources.py) | Mix in a functional report or VIP page from another merge. | Each reviewer checks every page it uses against the native database fingerprint and the report-time digests. |
| [Custody mutation runner](../../verification/dma/flow/cdc-custody.sh) | The same negative log contains both the expected fatal and the success marker. | The runner fails. The regression self-test also fails when a forbidden input appears in its results. |
| [Testbench identity](../../verification/dma/coverage/report/coverage_inputs.py) | Change the digest of the task checker or a covergroup. | DMA and AXI qualification require a reviewed testbench manifest, including the software oracle. |
| [Run directory ownership](../../tools/rtl-flow/environment.sh) | Two launchers reach the target directory creation concurrently. | Exactly one acquires the directory. |
| [Merge equivalence](../../tools/rtl-flow/coverage/compare-merges.sh) | Supply different flat/tree scores or input counts with Python optimization enabled. | The comparison fails before publishing the equivalence result. This diagnostic measures aggregate equivalence. |
| [Regression completeness](../../verification/dma/coverage/report/qualification.py) | Omit a planned test/seed or a required checker rejection. | DMA qualification reconciles the full plan with the merged runs and checks the mutation commands, diagnostics and exits against the same build. |
| [Waiver evidence](../../verification/dma/coverage/report/qualification.py) | Point at an absent documentation section or present proof results for another design or proof program. | Qualification checks the evidence anchors, hardware and program identities, and the reviewed set of named proof outcomes. |
| [C header publication](../../model/modeling/crates/contract/src/bin/header/publish.rs) | One role header cannot be replaced. | The exporter stages the output set before replacing files, serializes writers and restores earlier replacements on a publication error. |

The snapshot manifest preserves raw provenance. Coverage and formal evidence use
a separate, location-independent hardware identity. The static crossing reviews
retain exact compiler-input, tool, constraint and finding identities. The two
dual-width reviews additionally accept the checked source inventories for the
file-list transport and unit-test changes.

## Qualification after the repairs (2026-12-04)

The coverage checks used fresh detail reports from the two archived native
databases. The test and seed counts below are the original simulations. Both
reviews reproduced the original assertion, functional and code-coverage
results, with zero open line, branch, condition, FSM or external port toggle
points after the reviewed waivers. Internal signal toggle remains diagnostic.

| Channels | Planned simulations verified | Expected checker rejections | Functional bins | Selected AXI VIP bins | Unresolved CDC / RDC |
| --- | ---: | ---: | ---: | ---: | ---: |
| 2 | 269 | 9/9 | 125/125 | 80/80 | 0 / 0 |
| 8 | 428 | 9/9 | 233/233 | 80/80 | 0 / 0 |

Both profiles passed fresh crossing runs and all four waiver proof programs.
Substituting the hardware identity, proof source digest or a named verdict
caused qualification to fail in each case. A separate native flat/tree merge
of nine databases returned identical aggregate scores with optimized Python.

The moved two-channel snapshot passed RTL compilation, aligned Copy simulation,
the mailbox and queue custody checks, and synthesis preparation. Aligned Copy
also passed on the simulation-only CDC latency build. The latest full mapped
timing results remain the archived results below.

All five generated contract outputs and the contract crate tests passed. Strict
Clippy passed on Rust 1.96. Rust 1.100 also reports four empty-enum diagnostics
from the existing register macros on the unchanged checkpoint.

## Follow-up audit (2026-12-04)

The second audit exercised the normal launchers with inconsistent outputs and
then repeated qualification on the real archives.

| Boundary | Failure reproduced | Acceptance check |
| --- | --- | --- |
| Final synthesis | A successful tool exit and completion message masked negative timing results. | The launcher requires the final setup marker, a finite nonnegative slack, successful setup and crossing status, and the QoR report. A native memory test completed mapping and reopened the mapped database. |
| CDC/RDC | A clean marker could pass with a missing count file or an unresolved finding. The review identified the HDL directory contents independently of compilation order. | The reviewed counts must account for every raw finding, with zero unresolved. Reviewed and unresolved reports are retained. The review digest follows the actual ordered HDL list. Both production profiles passed fresh CDC and RDC runs. |
| Coverage provenance | A simulation label could disagree with the seed stored in the merged database. A duplicate database row or a substituted design database digest could also pass. | Both closure checks reconcile native invocation records with the run directories and check the positive receipts. Each configuration also passed with nine freshly executed checker rejections. |
| Simulation inputs | A smoke compiler could change its input list and still report success. A space in a native source path prevented attribution of logic coverage. | Smoke and custody runs bind the resolved list. Repeating attribution with spaces in the source paths reproduced all 299 two-channel logic holes. |

The two DMA and two AXI closure results reproduced the counts above. The
post-map checks also passed on both original production archives with worst
setup slack of 0 ps. Full production mapping remains at that checkpoint. The native
synchronized CDC probe confirmed that a clean severity filter can produce an
empty `unresolved.rpt`. Its file must exist and the count record must confirm
zero findings. The workspace all-feature tests and strict lint check passed on
the documented Rust 1.96 release toolchain.
On Rust 1.100, a separate comparison found the same 73 workspace-wide strict
Clippy diagnostics at the same locations in the unchanged and audited sources.

## Checkpoint evidence

- Fresh two- and eight-channel snapshots each matched all 56 archived HDL files
  byte for byte. The profile and packaged implementation resources also matched.
- The 269 two-channel and 428 eight-channel positive results matched their
  respective plans by test **and** seed. Each profile also had nine expected
  checker rejections in its separate negative-control run.
- Regenerating the DMA detail reports from both archived native coverage
  databases and rerunning the DMA and AXI closure checks reproduced all four
  archived review results exactly.
- The archived final synthesis and crossing artifact checksums validated for
  both profiles. Both synthesis reports recorded 0 ps worst setup slack under
  the control-budget assumptions. The two- and eight-channel reviews each
  resolved all 37 CDC findings and all 2,386 and 4,498 RDC findings respectively.
  These are archived implementation results. Physical SRAM and routed timing
  retain the qualification limits in the [implementation review](memory-budget-review.md).
- Fresh checks included the five generated contract outputs, 117 model scenario
  and related tests, the configuration, snapshot, merge and runner self-tests,
  and an aligned-copy simulation. The real mailbox and queue custody runs each
  passed their positive case and rejected all four mutations. Each negative log
  was also checked directly for a conflicting success marker.
