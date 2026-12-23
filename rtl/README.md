# PDMA Copy Engine RTL

For code-corresponding block diagrams, state machines and timing, see the
[implemented microarchitecture](../docs/rtl/microarchitecture.md) and
[performance report](../docs/rtl/performance.md).

The typed slot candidate requires both packages from
[my-veryl-cells at a7fc52e9](https://github.com/shady831213/my-veryl-cells/tree/a7fc52e9d3be9bbd3b9afabcb55b51876fc10eab).
The published pins alone cannot build this checkpoint.
For review, generate a temporary project with [configuration.py](flow/configuration.py)
and add native `path` overrides on `my_common_cell` and `my_generic_tech_cell`.
Point each override at the matching directory in that checkout.
Update the tracked manifest and lock file together after the shared release.

This directory contains the in-progress core RTL for PDMA, a programmable copy
engine for virtualized systems. The managed resource-control and platform-integration layers remain
outside the first RTL phase; see the [project overview](../README.md).

The first implemented slice is the DMA register-access path: AXI4-Lite 32/64,
independent register-to-core CDC and channel/ring register owners. The standalone top exposes one unrestricted `cfg`. The two-port top gives Host a Work aperture and firmware an Admin aperture; each AXI-Lite port has its own clock, mailbox and response credit. DMA integration tests cover it alongside the standalone frontend test in `my_common_cell/tests`.
The [DMA execution slice](../docs/rtl/minimal-copy.md) now connects
this path to one shared execution engine. All nine command families in the
[command contract](../model/modeling/docs/copy-engine.md) have RTL implementations.
The AXI5 profile can enable 32- and 64-bit Atomic and Semaphore independently.
Fence32/64 writes a software-observable marker after prior channel work.
The [bandwidth matrix](../docs/rtl/performance.md) measures aligned and
misaligned copies across 32–512-bit ports. The main matrix uses one pair
of lane offsets per width. A separate [two-channel sweep](../docs/rtl/performance.md#不同起点的影响)
checks 158 source and destination offset pairs across the five widths.
Physical closure remains open. Configuration-specific
functional and implementation results are recorded in the
[verification checkpoints](../verification/dma/results.md). The retained burst window and asynchronous
queues are described in the slice document; measured results are in the
[throughput review](../docs/rtl/throughput-review.md).
The subsequent [organization review](../docs/rtl/organization-review.md) records
source ownership, package resource loading and flow/test cleanup.

The first RTL phase is **DMA only**, confirmed 2026-10-29. CPU implementation,
managed peripheral hardware, firmware execution and full subsystem integration
are deferred until DMA RTL converges. Keep external control/memory/notification
interfaces suitable for that integration; do not build those external owners now.

The [system specification](../model/modeling/docs/spec.md) defines observable
hardware, firmware, Host and platform behavior. The
[RTL architecture draft](../docs/rtl/architecture.md) records confirmed interfaces,
clock/reset requirements and decisions still needed before coding.
The [register-interface proposal](../docs/rtl/register-interface.md) develops the
32/64-bit access, submission and CDC rules; its implementation status separates
the tested register slice from outstanding lifecycle/datapath integration.
The related [memory interface](../docs/rtl/memory-interface.md),
[datapath](../docs/rtl/datapath.md) and [reset/CDC](../docs/rtl/reset-cdc.md) drafts
define transaction ownership and identify correctness constraints on pipelining.
The [1..8 channel shared engine](../docs/rtl/multichannel.md) has an eight-channel
qualification requirement. Its configurable composition is described in the
[configuration contract](../docs/rtl/configuration.md); later work is listed in the
[architecture plan](../docs/rtl/architecture.md#后续执行顺序).
The implementation target is 12nm/Genus without ULVT,
core/bus 1GHz and reg 500MHz, with separate VC SpyGlass CDC/RDC checks; see
[implementation checks](../impl/dma/README.md).
Synthesis now uses an explicit [RAM boundary budget](../docs/rtl/memory-budget.md)
by default, with ordinary RTL ungrouping and boundary optimization enabled.
The [qualification record](../docs/rtl/memory-budget-review.md) distinguishes
mapped logic from excluded SRAM cost; the generic array mode remains available.

## Source ownership

| Path | Contents |
| --- | --- |
| `src/dma/` | DMA channels, shared execution, register behavior and bus endpoints |
| `src/dma/control/` | Register owners, IRQ delivery and global reset collection |
| `src/dma/datapath/execution/` | Command owner and its retained burst window |
| `src/dma/memory/` | Typed memory port, CDC queues and DMA-to-bus attribute mapping |
| `src/hw_components/` | Deferred placeholder for managed peripheral hardware; outside the first RTL phase |
| `src/tests/` | Native Veryl block tests and their local support |
| [`my_common_cell 0.4.0`](https://registry.veryl-lang.org/github.com/shady831213/my-veryl-cells/my_common_cell/0.4.0/) | Storage and transport primitives, AXI4-Lite register frontend, constraints and passive checkers from my-veryl-cells |
| [`my_generic_tech_cell 0.2.0`](https://registry.veryl-lang.org/github.com/shady831213/my-veryl-cells/my_generic_tech_cell/0.2.0/) | Generic RAM providers from my-veryl-cells |

Keep DMA in one native project, with reusable cells in their own library project;
the Rust module tree is not a prescribed RTL hierarchy.
The registry indexes both releases. Veryl resolves their exact versions in
`Veryl.toml` and fetches the revisions in `Veryl.lock` from
[my-veryl-cells](https://github.com/shady831213/my-veryl-cells). Compiler recipes
come from the pinned `external/my-veryl` submodule; see [tool setup](../tools/rtl-flow/README.md).
Do not create empty pipeline controllers or one project per proposed module.
Firmware stays software under `model/modeling/crates/firmware`; a hardware wrapper
does not own its policy or introduce another software runtime.

Veryl is the design source. Generated SystemVerilog, dependency checkouts,
filelists, simulator caches and waveforms are build artifacts. Use native
Veryl source discovery and dependencies. The selected top binds the bus types
and geometry to the DMA core. `Veryl.lock` pins the resolved dependencies.

Regenerate layout metadata from the Rust contract, then run the native checks:

```sh
# Repository root; use --write after intentional contract changes.
bash tools/rtl-flow/contract/veryl-layout.sh --check
cd rtl
bash ../tools/rtl-flow/veryl.sh fmt --check
bash ../tools/rtl-flow/veryl.sh build
VERYL_DUT_REUSE=0 bash ../tools/rtl-flow/veryl.sh test
VERYL_DUT_REUSE=0 bash ../tools/rtl-flow/veryl.sh test --backend cranelift
```

See [DMA register ownership and integration](src/dma/README.md) and
[test coverage](src/tests/README.md) before wiring another owner.

Cell unit tests stay with [my-veryl-cells](https://github.com/shady831213/my-veryl-cells).
PDMA's tests cover integration with the resolved cells. The [DMA module tree](src/dma/README.md)
shows containment within each owner group without adding hardware wrappers.

## Verification and implementation

Use native Veryl tests for local state transitions and interfaces. DMA-level
VCS/UVM/VIP verification belongs in [verification/dma](../verification/dma/README.md).
Design-specific implementation profiles and reviews belong in [impl/dma](../impl/dma/README.md);
generic tool adapters live in `tools/rtl-flow/implementation`. Reusable cell
constraints/checkers are declared by their Veryl package and travel in snapshots.
Model scenarios remain executable software/hardware semantic references, not
cycle-accurate golden traces.
Initial testbenches drive DMA ports directly and supply memory/fault/timer/IRQ
behavior. They do not require a CPU, synthesized firmware or a recreated managed subsystem.

[Tool integration](../tools/rtl-flow/README.md) pins an unpatched upstream
Veryl compiler and standard library through the shared `my-veryl` helper.
The helper owns the compiler regression tests; PDMA qualifies the generated DMA design.

## Static integration profiles

Run `veryl build` from `rtl/` to build the default `pdma_rtl_DmaConfigured`
top. The native [manifest](Veryl.toml) owns the independent properties and
selects one physical port declaration in `build.sources`: `top/axi5` exposes
AWATOP and `top/axi4` omits it. Each instantiates `DirectDma` as `dma`.
The corresponding `top/axi5_managed` and `top/axi4_managed` roots instantiate
`ManagedDma` with two independently clocked register ports. To build another configuration natively, select its top source root and
set its properties in the manifest.

For verification or implementation, use
`bash rtl/flow/snapshot.sh NEW_OUTPUT [PROFILE_JSON]`. A JSON override can supply
any subset of the independent inputs, including `memory_axi_version`.
`PDMA_CHANNEL_COUNT` may select the count during snapshot creation.
The flow validates the inputs and keeps a private manifest, lockfile and output
directory per run so configurations can build concurrently from the same tracked
sources. VIP and implementation consume the resolved snapshot. Install
`rtl/flow/requirements.txt` in the environment that prepares these snapshots.

Synthesis constraints and testbench probes use the public top and source-level
instance paths (for example `dma/core/transport`). Treat a generic SV type name as
compiler output. The SV testbench binding reads the actual type of each AXI
port from the emitted top. An upgrade or a change to generic arguments can
change generated names and source lines. Recheck source-bound coverage and
CDC/RDC dispositions when their input fingerprint changes. After synthesis
ungrouping, the constraints resolve cells through their RTL origins.
See [configuration and parameter dependencies](../docs/rtl/configuration.md).
