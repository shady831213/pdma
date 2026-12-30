# DMA hardware

The direct and managed tops share one execution engine. Each channel owns
its registers, ring cursors and descriptor reservations. Function ownership,
managed access windows and context-table resolution belong outside the DMA core.

The source tree groups hardware responsibilities. Module directories show containment;
packages and interfaces instead declare shared types/protocols within that responsibility.
The register request/response protocol lives in `my_common_cell::RegisterPort`. AXI
pairing belongs to the frontend, and DMA register decoding belongs to the control plane.
See the [implemented microarchitecture](../../../docs/rtl/microarchitecture.md)
for the actual instance tree, arbitration owners, state machines and pipeline cuts.
Directory nesting does not add Veryl namespaces, wrappers, registers or latency.

```text
../integration/
  direct.veryl                   DirectDma, one register port
  managed.veryl                  ManagedDma, independent Work and Admin ports
  profile.veryl                  Profile inputs, derived dimensions and AXI types
core.veryl                       DmaCore, shared control, datapath and memory transport
generated/contract.veryl         Generated contract constants
control/
  control.veryl                  DmaControl, registers, IRQ delivery and reset collection
  channels.veryl                 DmaChannels, typed engine/resource boundary
  registers/
    port.veryl                   DmaRegisterPort, one frontend and mailbox per port
    bridge.veryl                 DmaRegisterBridge, core handshake and retained response
    operation.veryl              Commit and result wires, direct port routing
    access.veryl                 Register access validation
    state.veryl                  Ring configuration, actions and status
    bank.veryl                   DmaRegisterBank, concurrent access and collision policy
    discovery.veryl              Immutable discovery data per port
    admin.veryl                  DMA controls and per-channel reset requests
    channel/channel.veryl        ChannelRegisters, channel state and effects
    channel/ring.veryl           RingRegisters, ring configuration and cursors
datapath/
  datapath.veryl                 DmaDatapath, fetch arbitration and engine connection
  fetch.veryl                    ChannelFetch, descriptor reservations and assembly
  execution/
    engine.veryl                 DmaExecutionEngine, command arbitration and execution
    command.veryl                Accepted command context and phases
    descriptor.veryl             Encoding validation and context references
    atomic.veryl                 Atomic operation and operand translation
    wait.veryl                   Word-width comparisons
    maintenance.veryl            Drain and Abort frontiers and status
    copy/segments.veryl          CopySegments, SG validation and endpoint spans
    copy/window.veryl            CopyWindow, Copy/Fill rows and retained Copy data
memory/
  transaction.veryl              Request, receipt and transaction geometry
  port.veryl                     Engine port and independent bus lanes
  cdc.veryl                      DmaMemoryCdc, request queues and shared return queue
  axi/endpoint.veryl             DmaAxiMaster, arbitration and atomic reservation
  axi/encoding.veryl             DMA ID, USER and response semantics
  axi/{read,write}.veryl         AXI lane tracking and byte steering
  axi/atomic_return.veryl        Atomic old-value assembly and R/B completion
```

Both tops instantiate `core: DmaCore`. Fetch uses `OrderedSlotPool` for
descriptor reservations. Copy uses `OrderedSlotCursors` directly because
each row already tracks its own availability. Each AXI lane uses a
`KeyedSlotPool` to retire physical rows in issue order per ID. The request
and response IDs enter on separate sidebands. All three cells live in
`my_common_cell`. `DmaChannels` carries control/engine wires.
Each channel's registers remain in `core.control.registers.channels[i].owner` and its
rings in `command_ring`/`event_ring`. Accepted-command state and retained bytes
belong to the execution engine. One shared RAM is banked across channels; there
is still one shared engine, not one engine per channel.

A different engine can connect to the same channel and memory ports. It must
honor admission, cursor-update, error and reset/drain obligations; control does
not inspect its FSM or private buffers. The crossing owns the CDC queues and the shared bus master owns outstanding
credits, so replacing an engine does not require copying that transport. Neither
boundary adds a pipeline register. See [configuration](../../../docs/rtl/configuration.md)
for independent inputs, derived geometry and qualified-profile limits.

The configured simulation/implementation top adds only a static `dma` instance
under `DmaConfigured`. Its native type arguments, VIP settings and implementation
inventory come from the same immutable profile. Hierarchical checkers and design
constraints use this actual instance tree.

## Implemented register path

`DmaRegisterPort` pairs AXI4-Lite requests in the shared
`AxiLiteRegisterFrontend`. A `DuplexMailbox` crosses to the core clock.
Each port has its own response credit and immutable discovery decoder in
`DmaRegisterBridge`. Only a committed operation may update a register.

`DirectDma` routes its single port to both register owners through
`DmaDirectRegisterRoute`. `ManagedDma` connects Work and Admin directly.
An Admin access to the administration region can commit alongside a Work
access. Admin can read channel state. An Admin write to a channel requires
`admin_work_write_enable` and loses to a simultaneous committed Work write
to that channel. A denied write returns an access error without changing state.
The selected channel owns the only copy of each ring's configuration and cursors.

`generated/contract.veryl` is generated from contract metadata. It contains offsets,
permissions, field masks/positions, enum values and command/event record geometry.
The application selects `DmaRegisters`, `Command` and `Event`; the generic schema
Veryl backend traverses dependencies and emits bank geometry from the map
definitions. No DMA address formula or Veryl renderer remains in the application.
Tests cross-check the admin-page boundary. Generated geometry functions assume
valid instance parameters; they are not runtime software configuration validators.

Supported integration parameters are a 32-bit register address, 32/64-bit AXI4-Lite
data and 1..8 channels. Each production port uses offsets from zero. The
standalone register blocks also support a page-aligned `BASE_ADDR` when the
complete map fits the 32-bit aperture. These are elaboration/integration obligations, not
software-programmable settings. The interface does not implement a wider-address
decoder. The register access matrix is specified in
[register-interface.md](../../../docs/rtl/register-interface.md).

## Register-to-control boundary

`DmaControl` connects `DmaRegisterBank` to the live `DmaChannels` interface.
It routes the channel IRQ levels to the top level and gates the device-fatal IRQ.

- `command`, `events` and `configuration` expose the per-channel register state.
  `command_advance` consumes one descriptor. `event_advance` publishes a
  completely written error event. Cursor credit alone cannot authorize a
  memory access. Execution also checks enable, lifecycle and geometry.
- `status` comes from the execution owners. `actions` carries core-clock pulses
  on successful register commits. A new Trap takes priority over a simultaneous
  acknowledgement.
- `reset_all` closes global admission. Each owner signals `clear` after cleanup.
  `global_clear` requires completion from every affected channel.

Cold reset asserts together across the core, memory and all configured register
clock domains. The enclosing reset tree synchronizes release to each clock.
A released source may buffer before its peer starts. Independently resetting one live domain
is unsupported. Software channel/DMA reset must leave the transport running.
A managed integrator can hold `memory_stop` high on the core clock through
physical reset. The controller starts or joins a global drain and latches
`memory_drained` when the last channel clears. This indication covers memory
traffic only. The integrator must stop and drain the register ports separately.
[ManagedSubsystem](../../../subsystem/src/managed.veryl)
combines both conditions after the Work and Admin domains return their drain acknowledgements. Direct and ordinary configured tops leave this
request low.

The memory endpoint has independent read/write lanes and ordered return tracking.

`DmaCore` supplies one shared memory endpoint and one engine across 1..8 channels.
The engine executes linear/SG Copy, Write, Fill, Wait, Timestamp, Fence32/64 and
Trap. AXI5 profiles can enable Atomic and Semaphore at each supported operand
width. See the [configuration](../../../docs/rtl/configuration.md). Software reset
closes the target channel's admission and consumes its accepted memory receipts
before register clear. Global reset collects all channels' cleanup. See
[multichannel ownership](../../../docs/rtl/multichannel.md).
Native tests verify digital handshake/state behavior; bundled-data CDC constraints
and CDC/RDC/timing signoff remain required.
