# Bare-metal firmware

The [boot policy](src/lib.rs) is a safe, allocation-free `no_std` library.
Boards supply a `ManagementPort` and register bases. The port must preserve
program order and complete each aligned device transaction before reporting
success. The board installs its external interrupt handler before boot.
Boot discovers channels, closes windows and enables DMA fatal reporting
before publishing readiness.

The [Rust generator](../model/modeling/crates/contract/src/bin/fw_layout)
shares the [management schema roots](../model/modeling/crates/contract/src/bin/subsystem)
with the Veryl and SystemVerilog exporters. It also includes DMA discovery,
global control and channel reset registers.
The [register words](src/layout/registers.rs) and [map offsets](src/layout/maps.rs) describe physical
layout. The board supplies base addresses and enforces access rules.

The [control records](src/layout/records.rs) use little-endian 32-bit words.
Use `from_words` and `into_words` for complete entries. They preserve unknown
enum codes for firmware to handle and zero output padding.
Only access live ring cursors individually using their generated offsets.
Writing a whole queue descriptor can overwrite a peer update.

The [control task](src/control.rs) supports AcquireChannel, ResetChannel,
ReleaseChannel, ResetDma, ResetEvents and the four Context operations on PF 0's control queue. The board
supplies the number of valid channel owners to `Control::new` independently
of the hardware channel count. The reference board permits PF 0 and VF 1.
Only the PF manages the device and its event queue. Firmware validates and retains
ring geometry on attachment. It checks
response space before taking a request, notifies the PF of command space,
executes the request, then publishes and notifies the response.
An out-of-range target returns InvalidFunction. Reset or release with a valid
target other than the current owner returns PermissionDenied without closing
the window or writing Admin. Invalid or unallocated channels and resource
exhaustion also receive ordinary error responses.

The [context manager](src/control/contexts.rs) discovers the hardware capacity.
CreateContext publishes the owner and Default or PASID attributes by writing
valid last. DrainContext and AbortContext leave the entry live. DestroyContext
uses Drain and clears valid after a healthy completion. A live ring prevents
cleanup. A stopped channel returns a failure with the first affected channel
owned by the requester. See the [lifetime rules](../model/modeling/docs/context-contract.md)
before recycling a slot. The management port uses one 32-bit request write.

The [channel manager](src/control/channels.rs) grants the lowest free channel.
Before the PF requests reset or release, the owner must quiesce and
[synchronize Work writes](../model/modeling/docs/function-isolation.md#synchronizing-the-work-port)
through its own mapping, then notify the PF via a platform-specific path.
Firmware closes the window, writes the channel reset word on Admin and polls
until DMA returns zero. Reset reopens the disabled, unconfigured channel for
the same owner. Release frees the slot with its window closed. The owner must keep
the old mappings and buffers valid until the successful response.

Reset blocks this serial service until the memory system makes progress.
If it stalls, the platform watchdog must handle recovery. A timeout never
permits buffer reuse or reassignment. A failed reset status read leaves the
window closed and the response unpublished.
All memory accesses use aligned words. The board must provide an uncached,
ordered control aperture or implement equivalent ordering and cache management.

### DMA failure and PF events

The [fatal handler](src/control/fatal.rs) checks sticky DMA status at
startup, on wake and while waiting for a channel reset. Even with a full
response ring, it closes every Work window, masks the fatal interrupt and
retains allocations. A fault before attachment is reported once the event
transport is available. An accepted reset still has to drain. Affected
channel operations return DeviceFailed without freeing or reopening a grant.

The [event producer](src/control/events.rs) publishes one DmaFatal record per
episode. If the ring is full, malformed or inaccessible it latches the first
error, stops publication and still rings the event doorbell. PF must check
event status before consuming a record. After coordinating recovery, PF can
repair the ring with both cursors at zero and request ResetEvents. Lost
events are never replayed. ResetDma waits for the DMA reset to finish and
rechecks fatal status after re-enabling the interrupt. It preserves the
control queues, event error and grants, leaving all windows closed.
See the [system contract](../model/modeling/docs/fatal-events.md) for the
host's lifetime and recovery obligations.

### Reference platform

[The interrupt handler](reference/src/interrupt.rs) claims the PF request
interrupt, sets a work flag and completes the claim. For a DMA fatal level
it defers completion until main has serviced the source. Main waits at
WFI with local external interrupts enabled and global dispatch masked across
the last flag check. The ISR wakes the task. Only main touches the rings.
This reference supports Default control memory in the board's low-address
aperture. Invalid command/response geometry, unsupported operations or
management transport errors stop the service. The library can classify event
access errors returned by a fallible port. A synchronous access trap on this
board instead stops the hart.
The [model firmware](../model/modeling/crates/firmware)
remains the behavioral reference for subsequent management services.

The [reference board](reference/src/board.rs) uses the upstream
[vfw_core](https://github.com/shady831213/vfw_rs) startup ABI, a single RV32IMAC
hart and, by default, 256 KiB of local RAM. [platform.toml](reference/platform.toml)
defines the base and size of hart RAM and PF shared memory. The board build
generates the linker memory region and the firmware's PF access bounds from
that file. Set `PDMA_BOARD` to an alternate board file when preparing the
[co-simulation images](../verification/subsystem/README.md). A different board can replace the memory map, early initialization,
MMIO access, trap handling and idle policy. Unsafe code is confined to the
reference board and its entry ABI. Unexpected traps stop the hart. A failed
register operation reported by a port is distinct from a CPU that cannot
publish its report. The PF must bound its wait.

The optional `mailbox-test` feature adds the verification RPC to the reference
image only. Its [linker script](reference/mailbox-test.x) places the vfw queue
in the ELF's `.mailbox` section. The simulator resolves that section by name.
A blocking call masks local interrupts, so its reply must be independent of
the calling hart's ISR. Normal firmware never waits for a verification peer.

Run the [subsystem tests](../verification/subsystem/README.md) to build and execute
the ELF. The generator uses `rustfmt` from the active Rust toolchain. Run
the following commands from the repository root after a schema change.
The contract tests and subsystem preparation check all three Rust outputs for drift.

```bash
contract=model/modeling/crates/contract/Cargo.toml
for view in maps registers records; do
    cargo run --locked --manifest-path "$contract" --bin pdma-fw-layout -- \
        "--$view" --write "firmware/src/layout/$view.rs"
done
cargo run --locked --manifest-path "$contract" --features export-rtl-layout --bin pdma-rtl-layout -- --subsystem --write subsystem/src/generated/contract.veryl
```

The model contract is a development dependency for ABI checks only. Its
standard-library implementation and the asynchronous model runtime are absent
from the target image.
