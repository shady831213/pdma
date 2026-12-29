# PDMA Copy Engine system specification

PDMA is a programmable copy engine for virtualized systems. This is the entry
point for its active system specification. The specified system includes the
DMA execution core, peripheral hardware and firmware. Host drivers and the
integration platform have explicit obligations; firmware is not an unspecified
external driver. The executable model and its scenarios validate observable
behavior, not a particular RTL microarchitecture.

## Scope and authority

The direct configuration contains DMA alone. The managed configuration adds
Function access windows, context resolution, management registers and firmware.
Managed requirements must not change the direct configuration's interfaces.
PCIe, IOMMU translation, caches and an actual interconnect are integration scope.
Function/context isolation here assumes the documented trusted-platform identity
and software lifetime/submission obligations. It does not establish complete
SR-IOV, PCIe FLR, ATS/PRI or logical-channel oversubscription support. The project
positioning does not move Function/PASID tables or allocation policy into the DMA core.

| Chapter | Normative subject |
| --- | --- |
| [Reset](reset.md) | Stop, retire, drain and reset completion; memory lifetime |
| [Control channel](control-channel.md) | PF/firmware requests, responses, ring ownership and cancellation |
| [Function isolation](function-isolation.md) | Grants, routing, managed DMA register access, privileged debug writes and pre-FLR obligations |
| [Contexts](context-contract.md) | Context bindings, maintenance frontiers, lifetime and non-faulting migration-copy obligations |
| [Pageable copy](page-fault-recovery.md) | Selected ranges, retained suspension, owner write-one resume and repair/lifetime obligations |
| [Fatal and events](fatal-events.md) | System fatal handling, PF events and managed recovery |
| [Copy engine](copy-engine.md) | Commands, dependency waits, atomics, external Timestamp sampling, Fence/Trap completion and channel error events |

The fatal/event chapter describes the managed recovery extension. Its verification
section records implementation coverage. Other
chapters describe the existing model except sections explicitly marked future.
The architecture goal and MVP documents are background, not additional acceptance
requirements. Removed specifications on the backup branch are not authoritative.

The copy-engine chapter replaces mandatory DMA success responses and IOC with
software-selected Fence/Trap boundaries and an errors-only channel event ring.
PF management responses and events remain independent protocols.
Fence and Timestamp target faults follow ordinary retained command recovery;
Timestamp retains its original sampled value through repeated faults. The external
timer is platform-owned, and harness ticks are not RTL cycle timing.

The agreed [non-faulting migration-copy usage](context-contract.md#non-faulting-page-migration-copy)
uses existing copy behavior with explicit software/platform preconditions. It is
distinct from copying pageable virtual addresses with recoverable faults. The
approved [retained suspension and owner resume](page-fault-recovery.md)
chapter specifies endpoint positions, platform fault identity, replay-safe access
boundaries, channel fault/resume bits, opaque platform source-tag correlation and
software lifetime obligations. Payload PageFault
retains the original command without a response or DMA IRQ/event; same-channel
successors wait while peers can run. Firmware lifecycle operations include parked
work. Metadata faults and other errors retain their prior policy. Physical channels
remain fixed with one shared engine; no oversubscription, barriers, true MMU or
PCIe integration is introduced. A transparent ATS+PRI retry port is a separate
platform boundary and does not require PDMA resume for its held transactions.

## Responsibility notation

- `HW-*`: DMA or peripheral hardware behavior, including visible register semantics.
- `FW-*`: required firmware behavior, part of this system specification.
- `HOST-*`: PF/VF software obligations and permitted interaction sequences.
- `PLAT-*`: integration guarantees supplied outside this system.
- `MODEL-*`: executable-model mechanics that are not RTL requirements.

Each new behavior must name its owner, trigger, observable result, failure result,
ordering and recovery boundary. Existing numbered obligations in the linked
chapters retain their identifiers. A successful test cannot waive a software or
platform precondition.

## RTL handoff

The evolving RTL architecture inputs, clock/domain ownership, register-bus
compatibility questions and performance criteria are recorded in
[RTL architecture preparation](../../../docs/rtl/architecture.md). That draft does not override
the normative chapters or claim completed RTL qualification.
The DMA core remains independently integrable. The separate
[managed reference](../../../docs/rtl/subsystem.md) exercises the firmware
and peripheral boundary with an external CPU, including PF control rings,
doorbell delivery, channel acquisition and PF Work permissions. The reference
test shares PF memory across firmware, host software and the DMA AXI target,
and checks data movement through Fence and Trap completion. The
[managed subsystem reset contract](reset.md#managed-subsystem-reset)
also covers integration obligations beyond the managed reference.

Contract schemas define relative register placement, field access, wire encodings
and instance-sized banks. Generated Host and firmware headers are projections of
the same contract, not independent ABI definitions. Platform bases remain inputs.

RTL must preserve the specified ordering of descriptor acceptance, memory side
effects, completion/event publication, notifications and reset completion. A Rust memory
call completes within one model step; an RTL port may have multiple outstanding
transactions. Channel and DMA reset must retire **all** affected transactions and retained
work. Physical subsystem reset has a separate quiesce boundary. It must settle
all external obligations, and may discard work with no remaining external effects. Neither
reset nor fatal implies rollback of externally completed writes.

Reset completion has no minimum latency. Software requests reset and observes
completion through correctly ordered MMIO; it need not first observe busy.
Reset control must not be blocked by data-path backpressure. Affected resident
pipeline state must be flushed and external obligations drained before completion,
while a scope with no such state may complete as soon as its configuration is reset.

RTL design must additionally fix bus protocols, CDC, outstanding transaction
accounting, reset domains, physical interrupt transport and cache-ordering
mechanisms. Those decisions must implement the platform obligations here; the
absence of cycles, caches or transactions in this model is not evidence that they
are unnecessary. Verification links in each chapter connect requirements to model
tests and identify integration properties that still require RTL verification.
