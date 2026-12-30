# Managed subsystem verification

The [reference system](../../docs/rtl/subsystem.md) connects a two-channel
ManagedDma and management RTL to a PF driver and an RV32IMAC hart executing
the reference firmware. The CPU and PLIC are external platform models.

## One simulation host, two processes

```text
                       Rust supervisor
                         /         \
             Terminus + PLIC       RTL simulator + UVM
                firmware           PF driver, AXI VIP, DMA RTL
                   |                 |          |
                   +-- Unix stream --+          | AXI slave
                   |                 |          |
                   +---------- shared mapping --+
                               |          |
                            hart RAM    PF RAM
```

[The supervisor](flow/src/main.rs) creates a private temporary file on the
simulation host. Both processes map [the same bytes](link/src/memory.rs)
with vm-memory. There is no instruction-to-cycle ratio. Neither side waits
on a socket to read RAM.

* Hart RAM (default base `0x8000_0000`, 256 KiB) holds the ELF, stack and, in the
  mailbox test image, the vfw mailbox. The vhost service can inspect these
  bytes and call the [SV RPC implementation](env/mailbox/service.svh). The DMA target
  cannot address hart RAM.
* PF RAM (default base `0x4000_0000`, 1 MiB) holds the control rings, DMA rings and
  payloads. One JarvisUK allocator owns all allocations. The [PF software
  and AXI slave](env/memory/shared_memory.svh) use the same backing. The [hart
  adapter](iss/src/ram.rs) checks the control aperture on each access.
  The memory responder permits only PF 0 with Default addressing. The
  second Function exercises Work access and grant lifetime only.
* Aligned 32-bit cursor stores and loads use release and acquire. Partial
  writes touch only enabled bytes. Producers finish writing a slot before
  publishing it and ring the doorbell last. Consumers retain the slot until
  every reader, including the DMA, is finished. Cache maintenance, address
  translation and platform timing are outside this test.
* The [Unix stream](link/src/lib.rs) carries MMIO, interrupts and lifecycle
  events. One outstanding MMIO transfer can block the hart while the RTL
  clock advances. The [agent](env/cpu/hart_agent.svh) samples PF request pulses
  and the DMA fatal line independently. The [DPI transport](dpi/src/transport.rs)
  queues frames. The hart confirms delivery to PLIC source 1 for requests and
  source 2 for fatal. The ISS uses pending bits, so the adapter forwards the
  fatal level once per assertion. Firmware masks the source before completing
  the claim. Channel IRQs stay with the PF driver.
  An interrupt can arrive before an MMIO reply or wake the hart at WFI.
* The [platform](env/environment.svh) uses the [shared DMA VIP](../README.md) for the AXI memory slave,
  AXI-Lite Work master, register model, channel drivers, checkers and
  per-channel interrupt agents. Management and firmware MMIO use the
  subsystem bus drivers. Only the test may request termination at WFI.
  The runner stops both groups on failure and removes the socket and mapping.

## Scenarios

| Test | Checks |
|---|---|
| [boot](tests/boot/boot_test.svh) | Firmware reads the channel count, closes both windows and publishes Ready. PF makes progress while the hart sleeps. |
| [control](tests/control/control_test.svh) | Two requests share a wake. A single response slot forces backpressure. Checks publication order, wraparound, InvalidFunction, NoResources and an empty wake. |
| [lifecycle](tests/control/lifecycle_test.svh) | Hold a Copy write response while the PF reads WORK_SYNC and requests reset. Observe busy on Admin, release the response, check the old Fence did not execute, then release and reacquire the channel. Check peer retention, duplicate release rejection and a fresh Copy, Fence and Trap. |
| [ownership](tests/control/ownership_test.svh) | PF grants a channel to VF 1. Supply different Function IDs on AR and AW, reject foreign accesses and wrong-target reset/release, then reset and reassign to PF. Reject stale VF requests and run Copy, Fence and Trap on the new PF grant. |
| [permissions](tests/control/permissions_test.svh) | Independent stimulus without an ISS checks public discovery, closed and foreign windows, bootstrap, freeze, event status, Admin permission and reset retention. |
| [mailbox](tests/mailbox/mailbox_test.svh) | Eight vfw RPCs through vhost and mailbox_rs check guest stack arguments, SV writes and return values. A second doorbell arrives during the first pending RPC. The PLIC retains it until interrupts are unmasked. |
| [dma](tests/dma/dma_test.svh) | Checks closed Work reads and writes, a firmware grant, two real DMA copies, Fence64 visibility, Trap delivery and acknowledgement, and a second grant from a DMA-written control request. |
| [channel_error](tests/dma/channel_error_test.svh) | Inject a payload read failure and a command fetch failure. Check the owner's event or channel fatal status, successful peer traffic while the owner is stopped, and a fresh Copy after reset. |
| [fatal](tests/dma/fatal_test.svh) | Inject three reserved read responses on fetch. Check containment with a full response ring, event overflow, retained grants, independent ResetEvents repair and fresh transfers after recovery. |
| [fatal_drain](tests/dma/fatal_drain_test.svh) | Hold a peer's write response across a fatal notification. Require an observed busy global reset and no early control completion. Check both old Fences and a new transfer. |
| [fatal_release](tests/dma/fatal_release_test.svh) | Start ReleaseChannel, observe reset busy, then inject a global fault on the peer. Require a PF event before releasing the write response, DeviceFailed after drain and no grant reuse after ResetDma. |

The DMA test deliberately crosses ownership in both directions. Firmware
writes the first response. DMA copies that slot to a guarded host buffer
and the existing task checker compares the bytes. DMA also fills the next
control request from host staging memory. The PF waits for completion and
publishes only the cursor and doorbell. Firmware must decode the copied
request and grant channel 1. The scenario checks AXI backing activity,
channel identity and the absence of unexpected traffic outside the batch.

The reference uses common clocks. Tests stop the hart and reset the platform
before releasing live control buffers. Live subsystem teardown, VF memory and interrupt routing
and throughput qualification need separate scenarios. Faults of a fallible
firmware memory port are tested at the [library boundary](../../firmware/tests/control/fatal/events.rs).

## Reproduce

Initialize the pinned Veryl helper. Use stable Rust for contract generation
and a nightly with rust-src for the reference build. Set `PDMA_FW_TOOLCHAIN`
to choose the latter. The build and simulation hosts need a compatible Linux
ISA. The DPI archive links on the simulation host. Use the same JarvisUK and
AMBA VIP configuration as the DMA bench (`JVSUK_HOME`, `SVT_COMMON_HOME`,
`SVT_AMBA_HOME`, `DESIGNWARE_HOME`). See the [shared flow](../../tools/rtl-flow/flows.md).

Run preparation on the build host. Compile and run on the simulation host
with access to the images directory. Each invocation needs a fresh output
directory. Scenarios can run in parallel against the same build.

```bash
export GIT_MASTER=1
mkdir -p .run
run=$(mktemp -d .run/managed.XXXXXXXX)
flow=verification/subsystem/flow
bash "$flow/prepare.sh" "$run/images"
bash "$flow/compile.sh" "$run/images" "$run/build"
for test in boot control permissions mailbox dma lifecycle ownership channel_error fatal fatal_drain fatal_release; do
    bash "$flow/run.sh" "$run/images" "$run/build" "$run/$test" "$test"
done
```

The harness checks input hashes before and after each run. Success requires
a scenario marker, zero UVM errors and fatals, successful process exits and
an ISS marker when applicable. See `compile.log`, `rtl.log` and `iss.log`.
The default wall timeout is 120 seconds per scenario. Set
`PDMA_SUBSYSTEM_TIMEOUT` to adjust it.

For local checks run `cargo +nightly test --manifest-path verification/subsystem/Cargo.toml --workspace --locked`
and `cargo test --manifest-path firmware/Cargo.toml --locked`.
The [image adapter](iss/src/image.rs) loads only PT_LOAD segments and checks
the entry point so an attributes header at address zero cannot overwrite RAM.

## Board and per-test memory configuration

[platform.toml](../../firmware/reference/platform.toml) sets the two physical
RAM windows. To relocate either one, set `PDMA_BOARD` to a board file when
running `prepare.sh`. The prepared copy is hashed with the software images.
The linker, firmware access bounds, ISS and simulator use this same layout.
Each region needs a page-aligned base and positive size in multiples of
4 KiB, with a representable RV32 exclusive end. RAM must not overlap the
other region, the PLIC or the management MMIO window.

The [test configuration](env/configuration.svh) uses the whole PF region by
default. A [test](tests/base/management_test.svh) can override `configure(cfg)`
to set `cfg.heap_base` and `cfg.heap_size` in bytes or call `cfg.randomize_heap()`.
Explicit run options take precedence. They change the allocator's range
within PF RAM without rebuilding the firmware or simulator.

```bash
bash "$flow/run.sh" "$run/images" "$run/build" "$run/fixed" dma \
    --heap 0x40020000 0x20000 --seed 456
bash "$flow/run.sh" "$run/images" "$run/build" "$run/random" dma \
    --random-heap --seed 91
```

Use decimal or `0x` numbers. Seeds range from 1 to 999999999. Random mode
selects a nonempty range of whole pages. The allocator still places the
individual buffers with their required alignment. A successful run saves
the options in `scenario.txt`, the selected range in `heap.txt` and the
physical memory map in `platform.toml`. Replay with the same seed, inputs
and simulator in a fresh output directory.
