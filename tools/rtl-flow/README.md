# RTL tools

PDMA consumes the commit-pinned [my-veryl](https://github.com/shady831213/my-veryl)
submodule at `external/my-veryl`. Compiler recipes, patches, installer and compiler
regressions belong there. PDMA owns only the recipe selection in `toolchain.env`,
a forwarding launcher and its design/verification/implementation flows.

## Pinned compiler

Initialize the helper after cloning this repository:

```sh
GIT_MASTER=1 git submodule update --init external/my-veryl
bash tools/rtl-flow/veryl.sh --version
export PATH="$(bash tools/rtl-flow/veryl.sh --print-bin-dir):$PATH"
```

The selected recipe, `upstream-6e3ab8ad`, builds Veryl commit
`6e3ab8ada4bd5985fddbc7cd511c0147189fb6a3` and its standard library from
the upstream source archive. The recipe has an empty patch list. It pins
Rust 1.97.0, locked Cargo dependencies and the `release-verylup` profile.
The upstream commit includes the fixes for module parameter forwarding,
nested interface widths and struct member packing.
[Upstream fixes and regression cases](../../external/my-veryl/UPSTREAM.md#unpatched-compiler-6e3ab8ad).

The upstream installer verifies source, patches and cached executable bytes and
serializes installation. PDMA defaults its cache to `tools/rtl-flow/.run/tools`,
so an already verified installation can be reused. `MY_VERYL_CACHE_DIR` overrides
that location. Compiler cache reuse is not a fresh source build. Prerequisites and
build controls belong to the [helper README](../../external/my-veryl/README.md).
The launcher neither changes the user's default Rust/Veryl nor simulator options.

Keep `VERYL_DUT_REUSE=0` explicit for native tests while upstream
[issue #3576](https://github.com/veryl-lang/veryl/issues/3576) remains unresolved
for this pin. Compiler regressions now live in the helper's `regressions/` native
projects; run those with the selected compiler on PATH. DMA's native tests remain
in `rtl/src/tests`. `node --test tools/rtl-flow/tests/veryl_test.mjs` checks PDMA's
forwarding boundary; installer integrity tests belong to my-veryl.

### PDMA qualification for upstream-6e3ab8ad

On the 2- and 8-channel dual-atomic profiles, the unpatched compiler produced
the same 56 SystemVerilog files, in the same order and byte-for-byte, as the
previous compiler. The seven package resources, integration bindings and
configuration matched as well. Both CC and Cranelift passed all 51 native
DMA tests on each profile. The coverage executable and waiver proofs bind
to the compiler-specific snapshot. See the [verification checkpoint](../../verification/dma/results.md#unpatched-upstream-compiler-2026-12-09).

### PDMA qualification for upstream-7e5c4e61

Both the 2- and 8-channel dual-atomic profiles built with the published cell
dependencies. All 51 native tests passed on CC and Cranelift for each profile
at seed 23 with DUT reuse disabled. The 64-byte Copy test observed 10 bus
cycles between write responses with no stalls and 12 with backpressure,
matching the previous compiler on that test.

Fresh UVM builds of the two profiles each passed all 135 DUT scenarios at
seed 19 with randomized clocks. Each build also rejected all nine checker
mutations with their expected diagnostics. Timing, CDC and RDC results
remain bound to their original snapshots.
The [cell integration qualification](../../docs/rtl/organization-review.md#published-cell-integration-2026-12-08)
records the subsequent 0.3.0/0.1.2 package results with this compiler.

### PDMA qualification for upstream-75c47070

With native DUT reuse disabled and seed 23, the old and new compilers matched on
all 32 DMA tests by name, status and reported output on both requested backends
(CC and Cranelift). The CC runs enabled backend validation on every step.

For the 2- and 8-channel profiles, 48 emitted SystemVerilog files matched
byte-for-byte, including all PDMA modules. The standard library added its utility
package and changed its RAM to use a clipped address width and a packed
initial-value parameter. All six packaged constraint and checker files matched.
Fresh UVM builds using the two new filelists each passed all 39 DUT scenarios
at seed 19 and rejected all nine checker mutations with the expected diagnostics.
Physical implementation results and crossing reviews retain their original
snapshot identities.

## Shared cells

`rtl/Veryl.toml` selects `my_common_cell` version `=0.5.0` and `my_generic_tech_cell` version `=0.3.0`
from [my-veryl-cells](https://github.com/shady831213/my-veryl-cells).
`rtl/Veryl.lock` pins both published source revisions. Veryl resolves their source
and package-owned constraints/checkers through native metadata. There is no
PDMA-local source copy or dependency override. Cell development and native cell
tests belong to that repository; PDMA qualifies their use in its own design.

An immutable snapshot captures emitted RTL, dependency metadata, package resources,
the compiler repository revision, recipe/patch content hashes and design input
hashes. Generic IP transport does not apply waivers just because a dependency
exists. Generated file lists contain snapshot-local HDL names in compilation order.
Tool adapters also rebase historical absolute lists onto their verified local copies.
The raw manifest retains invocation provenance. Coverage and waiver proofs use a
location-independent digest of ordered HDL, compiler identity, configuration and
package resources. Updating a dependency or compiler pin requires downstream qualification;
old source-bound reviews cannot silently cover new inputs.

Veryl breaks ties between ready files by source path. Changing from a
local override to a Git dependency, or moving the cache relative to the
checkout, can change compilation order. Compare files by their full
project-relative output paths when diagnosing a difference. Preserve the
native file list and check its order separately before reusing evidence.

## Contract layout

`bash tools/rtl-flow/contract/veryl-layout.sh --write` runs the contract's `pdma-rtl-layout`
binary and writes `rtl/src/dma/generated/contract.veryl`. `--check` rejects absent or stale
output without overwriting it. The generators consume registry schema 0.3.0
without a local override. Generated packages use `#[fmt(skip)]`; handwritten RTL
uses normal Veryl formatting.

`bash tools/rtl-flow/contract/sv-layout.sh --write|--check` handles the plain-SV counterpart
at `verification/dma/tb/generated/register_layout.sv`. Its generator uses schema's
optional `export-sv` backend and preserves 64-bit layout parameters. `sv-records.sh`
uses the same feature for byte-record types. `uvm-registers.sh` uses `export-uvm-regs`
for RAL. These outputs serve independent consumers.

## Maintenance boundary

Never fix a compiler defect by hand-editing generated SystemVerilog or weakening
a DUT assertion. Submit reusable cell/compiler fixes to their owning repositories,
then deliberately update PDMA's pins after verification.

Design-specific testbench and implementation logic belong in `verification/dma`
and `impl/dma`. Generic implementation adapters stay under `implementation/`;
[package resources](ip/README.md) use native Veryl dependency metadata. These flows
remain tracked; see [flow configuration](flows.md). Keep machine-local settings
in a private deployment file, and raw tool reports, proprietary inputs and
credentials outside tracked content.
