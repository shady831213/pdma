# PDMA: A programmable copy engine for virtualized systems

PDMA provides programmable data movement, synchronization and recovery through
multiple channels sharing one Copy Engine. It supports a direct configuration
and a firmware-managed configuration for sharing resources between Functions
and address-space contexts. PCIe endpoints and GPU/SoC integration are target
environments; the engine's memory and control interfaces keep platform mechanisms
outside the data path.

## Architecture and implementation status

| Layer | Responsibility | Current status |
| --- | --- | --- |
| Copy Engine core | Channel arbitration, command execution, completion, fault/resume and independent channel reset | Rust functional model and DMA RTL for nine command families, plus context Drain/Abort |
| Managed resource control | Firmware channel allocation and lifecycle policy; peripheral MMIO permissions, Function/context resolution and notification routing | Managed model implemented. The [reference subsystem](docs/rtl/subsystem.md) runs RV32 firmware, grants Work access by Function and executes DMA commands against shared memory |
| Integration platform | Trusted requester identity, memory backing/translation, interconnect and interrupt transport | Injected model capabilities; actual PCIe/IOMMU integration unimplemented |

Function/context isolation and Default/PASID bindings are modeled under the
documented platform and software obligations. This is not a claim of complete
SR-IOV, PCIe FLR, ATS/PRI or logical-channel oversubscription support. Physical
channels remain instance-configured. The direct configuration remains usable
without firmware or virtualization management.

The active Rust model lives in [model/modeling](model/modeling/README.md). It
implements instance-configured channels with command/error-event rings, independent
linear/scatter-gather endpoints and one shared DMA execution pipeline. Copy, Write,
Fill, Wait, Atomic, Semaphore, Fence, Trap and Timestamp share its fault, retirement
and reset boundaries. Successful commands produce no response record: software
observes Fence storage and optional Trap notifications. Recoverable target page
faults retain work for owner resume while peer channels remain eligible.

Hardware behavior is deterministic and step-based. Memory backing, software CPU
execution and interrupt delivery are supplied outside the hardware model.
The six Rust libraries published as `hw-model-*` are maintained in
[hw-model-rs](https://github.com/shady831213/hw-model-rs).

The DMA RTL supports 1–8 physical channels sharing one engine for linear and
scatter/gather Copy, Write32/64, patterned Fill, Wait32/64, Timestamp, Fence32/64
and Trap. An unsatisfied Wait retains its place in the channel while peers can
use the engine. The context maintenance port accepts Drain and Abort for a
specified set of channels. Standalone integration uses one 32/64-bit AXI4-Lite
port for all DMA registers. Managed integration can split the same address map
between a Work port for channel operations and an Admin port for lifecycle
control. Each port has its own clock and can read immutable discovery information.
AXI5 profiles can enable native Atomic and Semaphore independently for
32- and 64-bit operands through `atomic32` and `atomic64`. Both default to off.
The [managed subsystem](docs/rtl/subsystem-integration.md) leaves the CPU
outside PDMA. Work, Admin, core and memory clocks can run independently.
PF control rings and doorbell interrupts drive firmware allocation and
recovery. The reference board lets PF 0 grant channels to itself or Function 1. The
Work port checks the requester on each read and write address. The retained
channel owner selects the DMA requester and interrupt destination. The test
platform gives PF and VF independent Default address spaces at the same
addresses. Only the PF shares control memory with firmware.
See the [implemented microarchitecture](docs/rtl/microarchitecture.md) and
[verification results](verification/dma/results.md).

## Repository structure

| Directory | Responsibility |
| --- | --- |
| `model/modeling/` | Executable Rust model, firmware, Host software, contract and system specification |
| `rtl/` | Reusable DMA RTL and native block tests |
| `subsystem/` | Managed peripheral RTL consuming the DMA package |
| `integration/` | Concrete DMA profiles and managed reference composition |
| `firmware/` | Bare-metal control firmware and reference RISC-V board |
| [`verification/subsystem/`](verification/subsystem/README.md) | Terminus and UVM tests for boot, permissions, control rings, mailbox RPC, DMA and managed reset |
| [`verification/dma_vip/`](verification/README.md) | Shared AXI agents, DMA register model, channel drivers, IRQ service and task checks |
| `verification/dma/` | Standalone DMA testbench, coverage and scenarios |
| `impl/dma/` | Synthesis, timing constraints and CDC/RDC analysis |
| `tools/rtl-flow/` | Toolchain and shared flow integration |
| `docs/rtl/` | RTL architecture decisions and model-to-hardware mapping |

## Current documentation

- [Model architecture and verification](model/modeling/README.md).
- [Reset contract](model/modeling/docs/reset.md): current completion and memory-lifetime guarantees.
- [Generated ABI header](model/modeling/include/README.md): generation and consistency checks.
- [System scenarios](model/modeling/crates/scenarios/README.md).
- [System specification](model/modeling/docs/spec.md): hardware, firmware, software and platform obligations, with the model-to-RTL boundary.
- [Roadmap and decisions](model/modeling/docs/firmware-dma-goal.md): implemented firmware-managed channels, Function/context isolation and copy-engine commands, and the [managed reset handshake](model/modeling/docs/reset.md#managed-subsystem-reset). Actual PCIe, IOMMU, FLR and logical-channel oversubscription remain outside the current implementation; ordinary DMA still runs without firmware.
- [First milestone: architecture MVP](model/modeling/docs/firmware-dma-mvp.md): implemented firmware-opened Host window and IRQ-driven DMA copy, with separate hardware, firmware and runtime responsibilities. Broader PCIe features remain future work.

## Historical background and references

- [Initial ideas](docs/white_boards/initial_ideas.md) and [conceptual model v0](docs/white_boards/conceptual_model_v0.md) are historical exploration, not current requirements or implementation claims.
- [Reference index](docs/references/README.md) collects research sources, not compatibility commitments.

The pre-rebuild architecture specification and v0.x plans were removed from the
working tree because they described obsolete interfaces. Their last retained
versions are available in Git at commit
`7f264595971aad5224d98276113a11efc63ee2db`, under `model/docs/`.
The pre-rebuild implementation is retained at commit
`51707fe1d38e261a188e1d0ac14243c0caf58127`.

## License

PDMA-authored content is dual-licensed under either the [MIT License](LICENSE-MIT)
or the [Apache License, Version 2.0](LICENSE-APACHE), at your option. This covers
the RTL, executable model, firmware, Host software, tools, tests and documentation.
The SPDX license expression is `MIT OR Apache-2.0`.

Third-party material retains its own copyright notices and license terms.
Dependencies and linked specifications are not relicensed by this repository.
Veryl compiler patch origins are recorded in
[my-veryl provenance](https://github.com/shady831213/my-veryl/blob/master/PROVENANCE.md).
