# Bare-metal firmware

The [boot policy](src/lib.rs) is a safe, allocation-free `no_std` library.
Boards supply a `ManagementPort` and register bases. The port must preserve
program order and complete each aligned device transaction before reporting
success. Boot discovers channels, closes windows and publishes readiness after
the reference board installs its external interrupt handler.

The [Rust generator](../model/modeling/crates/contract/src/bin/fw_layout)
shares the [management schema roots](../model/modeling/crates/contract/src/bin/subsystem)
with the Veryl and SystemVerilog exporters. It also includes DMA discovery.
The [register values and offsets](src/layout/registers.rs) describe physical
layout. The board supplies base addresses and enforces access rules.

The [control records](src/layout/records.rs) use little-endian 32-bit words.
Use `from_words` and `into_words` for complete entries. They preserve unknown
enum codes for firmware to handle and zero output padding.
Only access live ring cursors individually using their generated offsets.
Writing a whole queue descriptor can overwrite a peer update.

The [control task](src/control.rs) supports AcquireChannel, ResetChannel and
ReleaseChannel for PF 0. It
validates and retains the three ring geometries on attachment. It checks
response space before taking a request, notifies the PF of command space,
executes the request, then publishes and notifies the response.
Invalid Functions, invalid or unallocated channels and resource exhaustion
receive ordinary error responses.

The [channel manager](src/control/channels.rs) grants the lowest free channel.
Before requesting reset or release, the PF must quiesce the owner and
[synchronize Work writes](../model/modeling/docs/function-isolation.md#synchronizing-the-work-port).
Firmware closes the window, writes the channel reset word on Admin and polls
until DMA returns zero. Reset reopens the disabled, unconfigured channel for
the same owner. Release frees the slot with its window closed. The PF must keep
the old mappings and buffers valid until the successful response.

Reset blocks this serial service until the memory system makes progress.
If it stalls, the platform watchdog must handle recovery. A timeout never
permits buffer reuse or reassignment. A failed reset status read leaves the
window closed and the response unpublished.
All memory accesses use aligned words. The board must provide an uncached,
ordered control aperture or implement equivalent ordering and cache management.

[The reference interrupt handler](reference/src/interrupt.rs) claims the PF
request interrupt, sets a work flag and completes the claim. Main waits at
WFI with local external interrupts enabled and global dispatch masked across
the last flag check. The ISR wakes the task. Only main touches the rings.
This reference supports Default control memory in the board's low-address
aperture. Invalid geometry, unsupported operations or transport errors stop
the reference service. There is no live recovery from a transport failure.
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
The contract tests and subsystem preparation check both Rust outputs for drift.

```bash
contract=model/modeling/crates/contract/Cargo.toml
for view in registers records; do
    cargo run --locked --manifest-path "$contract" --bin pdma-fw-layout -- \
        "--$view" --write "firmware/src/layout/$view.rs"
done
cargo run --locked --manifest-path "$contract" --features export-rtl-layout --bin pdma-rtl-layout -- --subsystem --write subsystem/src/generated/contract.veryl
```

The model contract is a development dependency for ABI checks only. Its
standard-library implementation and the asynchronous model runtime are absent
from the target image.
