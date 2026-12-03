# DMA flow review

The review covers the model and contract generators, RTL configuration and
snapshot, simulation and regression runners, coverage merge and review, synthesis,
and clock/reset crossing checks at `5d7b6673d0f36ee4ede1a900a6bb0fd3b7346c00`.
The findings below concern how the flows decide whether a run can qualify the
design. Each includes a reproduction condition for a regression test.

## Open findings

| Priority | Entry | Observation and correction |
| --- | --- | --- |
| High | [Synthesis output checks](../../tools/rtl-flow/implementation/genus.sh) | A tool fixture returned success and wrote the completion marker and a valid intermediate checkpoint manifest. With both the final database and timing status missing, the adapter recorded exit zero. A missing file on the left of the shell `&&` list skips the size check. Require every stage-specific output to be a nonempty regular file and test both missing and empty outputs. |
| High | [Snapshot file list](../../tools/rtl-flow/snapshot.sh) | A copy of the two-channel snapshot passed its checksum verification, but all 56 HDL entries in its file list still pointed to the original directory. Simulation, synthesis and crossing analysis can read different files from the ones just verified. Resolve a canonical list relative to the verified snapshot at the tool boundary. Check that a moved snapshot can run with its original directory absent. |
| High | [DMA coverage review](../../verification/dma/flow/review_coverage.py) | Substituting the functional report from another two-channel merge with a different native database and different report bytes still satisfied both closure commands. The AXI review authenticates its own group pages. The DMA review reads several derived reports without checking their origin. Bind every consumed report to the completed merge and check the binding before interpreting it. |
| High | [Custody checker self-test](../../verification/dma/flow/cdc-custody.sh) | A simulator fixture printed both the success marker and the expected fatal diagnostic for each mutation. All four were reported as rejected and the runner returned success. A standalone negated `grep` does not abort under `set -e`. Explicitly fail on a conflicting marker. The [runner self-test](../../verification/dma/flow/selftest.sh) uses the same construct for two exclusion checks. |
| Medium | [Testbench review identity](../../verification/dma/flow/review_coverage.py) | Compilation records the environment and tests, but the closure identity selects only the top-level testbench and checker directories. Changing the recorded digest of the task checker in `env/checking` left the review identity valid. Include the expected-result checker and covergroup definitions in the identity used to qualify those results. |
| Medium | [Run directory ownership](../../tools/rtl-flow/environment.sh) | Two launchers that both passed the existence check before either created the target directory both acquired it successfully. Create parents first and acquire the leaf with an exclusive directory creation. Both callers must agree which one owns the output. |
| Medium | [Merge equivalence](../../tools/rtl-flow/coverage/verify.sh) | With Python optimization enabled, different dashboard scores and different source-record counts produced `metrics_equal=true`. Use explicit failure branches for qualification checks. This diagnostic compares aggregate metrics and input counts. Individual bin equivalence needs a separate comparison. |
| Medium | [Regression closure](../../verification/dma/flow/coverage_inputs.py) | The review verifies the merged test/seed pairs against the recorded successes. The final gate checks required test names and accepts a ledger with no mutation entries. A missing planned seed or missing negative-control run therefore has no independent completion check. Formal closure should consume the intended plan and the required rejection results; partial merges remain useful for diagnosis. |
| Medium | [Waiver evidence](../../verification/dma/flow/review_coverage.py) | A waiver referencing a nonexistent section of a real document passed closure. The gate checks file existence, including for proof scripts, and separately checks configured assertion witnesses. Validate document anchors and bind machine-checked proof results to their design and proof inputs where a waiver relies on them. |
| Low | [C header generation](../../model/modeling/crates/contract/src/bin/pdma-abi-header.rs) | Making the second output unwritable caused the command to fail after it had replaced the first header. Stage the three files before publication and preserve a consistent set on failure. |

Snapshot identity also affects repeatability. Two fresh builds of identical
inputs in different output directories produced equal HDL and different manifest
digests. Only `sources.f` and `metadata-v2.json` differed in those manifests.
Retain the original invocation paths for diagnosis and use location-independent
content identities for review and reuse.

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
