# Managed subsystem verification

The [reference system](../../docs/rtl/subsystem.md) connects a two-channel
ManagedDma and management RTL to PF/VF drivers and an RV32IMAC hart executing
the reference firmware. The CPU and PLIC are external platform models.

## Native integration profiles

[profiles](profiles/Veryl.toml) consumes `pdma_subsystem` as an external
Veryl dependency. The [three profiles](profiles/src/configuration.veryl)
exercise all four register ports, channel ownership, Copy, Fence and reset
on the last channel of 1-, 3- and 8-channel systems. A pin-level memory
responder checks identity, data and byte enables. The 3- and 8-channel
cases install a PASID binding, issue AtomicSwap32 or AtomicSwap64 and
separate R and B by 32 cycles in opposite orders. On a second boot, stop
between the two returns and check that acknowledgement waits for both
and the following Fence never executes. These profiles tie the four
clocks together and use no CPU. Their specializations stay out of the
reference simulator build. Run from the repository root.

```sh
cd verification/subsystem/profiles
export GIT_MASTER=1
bash ../../../tools/rtl-flow/veryl.sh test
bash ../../../tools/rtl-flow/veryl.sh test --backend cranelift
bash ../../../tools/rtl-flow/veryl.sh build
```

## One simulation host, two processes

```text
                       Rust supervisor
                         /         \
             Terminus + PLIC       RTL simulator + UVM
                firmware           PF/VF drivers, AXI VIP, DMA RTL
                   |                 |          |
                   +-- Unix stream --+          | AXI slave ------ VF RAM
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
  payloads. One JarvisUK allocator owns all PF allocations. The [PF software
  and AXI slave](env/memory/shared_memory.svh) use the same backing. The [hart
  adapter](iss/src/ram.rs) checks the control aperture on each access.
* VF 1 uses a separate allocator and private VIP memory at the same IOVAs.
  The test platform checks that the upper address word is zero and uses those
  bits privately to retain Function, PASID enable, PASID and denial at AR/AW
  handshake. The [memory responder](env/memory/function_memory.svh) routes by
  this identity, discards denied writes and supplies no data on denied reads.
  The testbench checks each transfer against the software-visible bindings
  and live buffer permissions. The RTL keeps the DMA address intact.
* Aligned 32-bit cursor stores and loads use release and acquire. Partial
  writes touch only enabled bytes. Producers finish writing a slot before
  publishing it and ring the doorbell last. Consumers retain the slot until
  every reader, including the DMA, is finished. Cache maintenance, page-table
  walks and platform timing are outside this test.
* The [Unix stream](link/src/lib.rs) carries MMIO, interrupts and lifecycle
  events. One outstanding MMIO transfer can block the hart while the RTL
  clocks advance. The [agent](env/cpu/hart_agent.svh) samples PF request pulses
  on Admin edges and the DMA fatal level on core edges. The [DPI transport](dpi/src/transport.rs)
  queues frames. The hart confirms delivery to PLIC source 1 for requests and
  source 2 for fatal. The ISS uses pending bits, so the adapter forwards the
  fatal level once per assertion. Firmware masks the source before completing
  the claim. Channel IRQs go to the current owner.
  An interrupt can arrive before an MMIO reply or wake the hart at WFI.
* The [platform](env/environment.svh) uses the [shared DMA VIP](../README.md) for the AXI memory slave,
  one AXI-Lite Work master and register model per Function, and one set of
  channel drivers, checkers and interrupt agents per Function and channel. Management and firmware MMIO use the
  subsystem bus drivers. Only the test may request termination at WFI.
  The runner stops both groups on failure and removes the socket and mapping.

The bus monitor counts PF doorbell pulses continuously. Synchronous PF
operations check both command consumption and response publication against
the ring cursors. Firmware can already be active when the PF submits a
request, so a pulse may precede the end of the PF's MMIO write. The DMA
scenario deliberately defers servicing the response until the hart sleeps.
The control scenario independently samples memory at each pulse.

## Scenarios

| Test | Checks |
|---|---|
| [publication](tests/control/publication_test.svh) | Concurrent request and response doorbells. Check one delivery per write before B, stop during delivery, stall B for 64 Admin cycles, then reset and check both directions again. |
| [boot](tests/boot/boot_test.svh) | Firmware reads the channel count, closes both windows and publishes Ready. PF makes progress while the hart sleeps. |
| [control](tests/control/control_test.svh) | Two requests share a wake. A single response slot forces backpressure. Checks publication order, wraparound, InvalidFunction, NoResources and an empty wake. |
| [lifecycle](tests/control/lifecycle_test.svh) | Hold a Copy write response while the PF reads WORK_SYNC and requests reset. Observe busy on Admin, release the response, check the old Fence did not execute, then release and reacquire the channel. Check peer retention, duplicate release rejection and a fresh Copy, Fence and Trap. |
| [ownership](tests/control/ownership_test.svh) | PF grants a channel to VF 1. Supply different Function IDs on AR and AW, reject foreign accesses and wrong-target reset/release, then reset and reassign to PF. Reject stale VF requests and run Copy, Fence and Trap on the new PF grant. |
| [quiesce_ports](tests/reset/quiesce_ports_test.svh) | Stop at an AW-only or W-only handshake and hold the resulting B response. Hold a committed Admin R while a second AR is stalled. Check no late management write commits and no early restart is possible. Runs without an ISS. |
| [quiesce_drain](tests/reset/quiesce_drain_test.svh) | Stop the hart. Start channel reset with a VF write outstanding, allowing a second channel to issue under another AXI ID. Release the newer B first during quiesce. Require the older B before acknowledgement, no successor Fence, and closed windows and invalidated bindings after physical reset. |
| [quiesce_wait](tests/reset/quiesce_wait_test.svh) | Stop after observing a real read of an unsatisfied Wait. Boot a fresh firmware session after reset, regrant the same channel and verify a Copy, Fence and Trap. |
| [permissions](tests/control/permissions_test.svh) | Independent stimulus without an ISS checks public discovery, closed and foreign windows, bootstrap, freeze, event status, Admin permission and reset retention. |
| [mailbox](tests/mailbox/mailbox_test.svh) | Eight vfw RPCs through vhost and mailbox_rs check guest stack arguments, SV writes and return values. A second doorbell arrives during the first pending RPC. The PLIC retains it until interrupts are unmasked. |
| [contexts](tests/dma/contexts_test.svh) | With three slots, distinguish PASID zero from Default at the same IOVA. Hold B through a Drain, reject cross-Function reads and writes, recover a stopped channel and reassign a released slot. |
| [context_fault](tests/dma/context_fault_test.svh) | Park VF Copy on a PASID read or default-space write. Drain must identify the blocked channel and return. Reject PF attempts to resume through Work. Require peer progress, VF resume followed by a successful Drain, and scoped Abort in a separate episode. |
| [context_abort](tests/dma/context_abort_test.svh) | Keep a Wait blocked and its Fence queued. Reject Abort on the active ring, abort the target context and verify an independent Copy after reuse. |
| [context_fatal](tests/dma/context_fatal_test.svh) | Hold a write response until global reset is busy. Trigger a peer fatal after firmware observes Destroy pending. Require a PF event and DeviceFailed while B is held, then drain the retained binding after reset and retry destruction. |
| [vf_peer](tests/dma/vf_peer_test.svh) | Hold a VF write response while the PF fetches its descriptor. Verify VF Fence identity after a PF Work write. Unmask the VF Trap after PF service. |
| [vf_concurrent](tests/dma/vf_concurrent_test.svh) | Require competing Work reads and writes. Each Function independently submits two Copy/Fence/Trap sequences, checks data and handles its own interrupts. |
| [vf_dma](tests/dma/vf_dma_test.svh) | VF 1 copies bytes with a Fence and Trap. PF bytes at the same IOVA and the PF IRQ handler must remain untouched. Hold a second Copy write response through ReleaseChannel, then grant that channel to PF 0 and check its Copy, Fence and Trap. |
| [dma](tests/dma/dma_test.svh) | Checks closed Work reads and writes, a firmware grant, two real DMA copies, Fence64 visibility, Trap delivery and acknowledgement, and a second grant from a DMA-written control request. |
| [channel_error](tests/dma/channel_error_test.svh) | Inject a payload read failure and a command fetch failure. Check the owner's event or channel fatal status, successful peer traffic while the owner is stopped, and a fresh Copy after reset. |
| [fatal](tests/dma/fatal_test.svh) | Inject three reserved read responses on fetch. Check containment with a full response ring, event overflow, retained grants, independent ResetEvents repair and fresh transfers after recovery. |
| [fatal_drain](tests/dma/fatal_drain_test.svh) | Hold a peer's write response across a fatal notification. Require an observed busy global reset and no early control completion. Check both old Fences and a new transfer. |
| [fatal_release](tests/dma/fatal_release_test.svh) | Start ReleaseChannel, observe reset busy, then inject a global fault on the peer. Require a PF event before releasing the write response, DeviceFailed after drain and no grant reuse after ResetDma. |

Specify injected errors with the driver's memory object and the IOVA.
The [test platform](env/environment.svh) resolves the corresponding VIP
address in [function memory](env/memory/function_memory.svh). The same
numeric address in a peer Function or another PASID must remain accessible.

The DMA test deliberately crosses ownership in both directions. Firmware
writes the first response. DMA copies that slot to a guarded host buffer
and the existing task checker compares the bytes. DMA also fills the next
control request from host staging memory. The PF waits for completion and
publishes only the cursor and doorbell. Firmware must decode the copied
request and grant channel 1. The scenario checks AXI backing activity,
channel identity and the absence of unexpected traffic outside the batch.

Both [Function environments](env/function_env.svh) use the same register
offsets. Their sequencers and register mirrors are independent. The
[platform interconnect](tb/bindings/work_fabric.sv) arbitrates the Work
port separately for reads and writes. The selected master keeps the read
until R, or the write from its first AW or W offer until B. The address
grants supply the two Function inputs to the DUT. The ownership test
requires both combinations of one Function reading and the other writing
the same channel. Each direction must return the correct access status.

For normal release the user first synchronizes Work writes. For managed
partial reset the platform stops new traffic and keeps response sinks live.
The [independent pin checks](tb/quiesce_check.svh) count accepted memory
addresses, last data beats and returned responses. They require no live
traffic or open register port at acknowledgement, which must persist
until reset. The [Work credit test](../../subsystem/src/tests/quiesce_port.veryl)
also exercises two accepted addresses followed by a stalled offer.
These checks apply to the four-domain AXI4 reference. CPU reset, external
bridge isolation and watchdog escalation belong to the platform. Firmware
memory port failures are tested at the [library boundary](../../firmware/tests/control/fatal/events.rs).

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
bash "$flow/compile.sh" "$run/images" "$run/build-0"
bash "$flow/run.sh" "$run/images" "$run/build-0" "$run/smoke" dma
```

To reproduce the [four-domain regression](flow/regression.txt), keep the
images and no-table build from above. Each row specifies Context capacity,
clock mode, seed and independent scenarios. Each scenario starts a fresh
simulation. The following serial replay stops on the first failure.

```bash
set -eu
for count in 1 2 3; do
    bash "$flow/compile.sh" "$run/images" "$run/build-$count" --contexts "$count"
done
while read -r count mode seed cases; do
    for test in $cases; do
        bash "$flow/run.sh" "$run/images" "$run/build-$count" \
            "$run/$count-$mode-$seed-$test" "$test" --seed "$seed" \
            --random-heap --clocks "$mode" </dev/null
    done
done < "$flow/regression.txt"
```

The four-domain regression passed all 136 invocations across 24 scenarios.
The 37 fixed, 9 tied, 14 target and 76 randomized runs used
12 distinct clock configurations in total. The randomized subset covered
nine distinct combinations of periods, phases, jitter and reset lengths.

The build records the table size in its hashed inputs. The runner checks the
scenario against that size before starting the simulator or ISS.

| Compiled Context entries | Scenarios |
| --- | --- |
| Any, including zero | `boot`, `control`, `mailbox`, `publication`, `permissions`, `quiesce_ports`, `quiesce_drain`, `throughput`, `throughput_stalled` |
| Exactly three | `contexts` exercises exhaustion and reuse |
| At least three | `context_fault` uses separate PF and VF rings and a VF PASID source |
| At least two | `context_abort`, `context_fatal` |
| Zero | Remaining scenarios submit DMA without publishing bindings |

The harness checks input hashes before and after each run. Success requires
a scenario marker, zero UVM errors and fatals, successful process exits and
an ISS marker when applicable. See `compile.log`, `rtl.log` and `iss.log`.
The default wall timeout is 120 seconds per scenario. Set
`PDMA_SUBSYSTEM_TIMEOUT` to adjust it.

For local checks run `cargo +nightly test --manifest-path verification/subsystem/Cargo.toml --workspace --locked`
and `cargo test --manifest-path firmware/Cargo.toml --locked`.
The [image adapter](iss/src/image.rs) loads only PT_LOAD segments and checks
the entry point so an attributes header at address zero cannot overwrite RAM.

## Managed throughput

Run `throughput` and `throughput_stalled` with `--clocks target`. Both use
a 16 KiB aligned PF Copy and a Fence in default memory. With a table, the PF
creates and destroys a real binding. Use at least 64 KiB for a custom heap.
The [shared AXI observer](../dma_vip/checking/performance.svh) checks full
beats, write strobes, transfer length and zero payload gaps. The software
checker also verifies the destination and red zones at Fence completion.

The stalled case holds the PF write response to a second channel's doorbell
while Work submits the first channel's Copy and waits for its Fence. The PF
driver checks that the response stays stable, then consumes the firmware
reply and releases both channels. This checks isolation of a blocked PF
response. It does not measure the time for firmware to allocate a channel.

For a matched standalone comparison, generate a DMA snapshot with
[`reference.json`](../../impl/subsystem/profiles/reference.json) and run
`pdma_zero_delay_long_test` on the same clock profile and seed. Compare
`COPY_THROUGHPUT`, `COPY_END_TO_END` and `COPY_HANDOFF`. Start the hardware
latency interval at descriptor AR acceptance. The submission interval also
includes the randomized register driver.

With seed 99011, the standalone run and the four Managed runs (0 or 3
Context entries, with and without a stalled PF response) all transferred
2,048 read beats and 2,048 write beats with zero payload gaps. Each took
2,113 bus cycles from descriptor address acceptance to Fence completion.
All 256 bursts handed off from last R to first W in 12 bus cycles.
Software submission to Fence varied from 2,133.125 to 2,139.125 ns. These
measurements cover this aligned, zero-delay case only.

## Clocks and reset

The [shared clock component](../dma_vip/clocks/clocks.svh) starts four clock
groups. The [test](tests/base/management_test.svh) sets their parameters
before reset. Select a mode with `--clocks`. Periods below are in ns.

| Mode | Work and PF | Core | Memory | Admin and firmware |
|---|---|---|---|---|
| `fixed` (default) | 10 | 6 | 14 | 14 |
| `random` | 9–15 | 5–17 | 4–11 | 7–19 |
| `target` | 2 | 1 | 1 | 2 |
| `tied` | 10 | 10 | 10 | 10 |

Fixed and target modes have distinct initial phases. Tied uses the same
phase on every clock. Random mode selects each phase, jitter and reset
length (5–12 local cycles) independently. The first reset runs in the
reset phase. Tests that restart the platform wait for quiescence, then
reset all four domains and wait for every domain to leave reset.

```bash
bash "$flow/run.sh" "$run/images" "$run/build-0" "$run/notice" publication --clocks tied
bash "$flow/run.sh" "$run/images" "$run/build-3" "$run/target" context_abort --clocks target
for seed in 77301 77380 77459; do
    bash "$flow/run.sh" "$run/images" "$run/build-0" "$run/drain-$seed" quiesce_drain \
        --clocks random --random-heap --seed "$seed"
done
```

Check the `[CLOCKS]` entry in `rtl.log` for the actual settings. Reusing a
seed across different scenarios may repeat the same clock configuration.
Independent clocks exercise protocol behavior. Static crossing checks and
timing analysis are separate qualification steps.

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
bash "$flow/run.sh" "$run/images" "$run/build-0" "$run/fixed" dma \
    --heap 0x40020000 0x20000 --seed 456
bash "$flow/run.sh" "$run/images" "$run/build-0" "$run/random" dma \
    --random-heap --seed 91
```

Use decimal or `0x` numbers. Seeds range from 1 to 999999999. Random mode
selects a nonempty range of whole pages. The allocator still places the
individual buffers with their required alignment. A successful run saves
the options in `scenario.txt`, the selected range in `heap.txt` and the
physical memory map in `platform.toml`. Replay with the same seed, inputs
and simulator in a fresh output directory.
