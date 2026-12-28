# Managed subsystem verification

The [reference system](../../docs/rtl/subsystem.md) connects a real two-channel
DMA and management RTL to a PF driver and an RV32IMAC hart executing the
reference firmware. The CPU and its PLIC are external platform models.

## How the two simulators advance

```text
                         Rust process supervisor
                           /                 \
              Terminus + firmware        RTL simulator + UVM
                CPU RAM, PLIC             hart_agent, PF software
                       |                   /          |
           CPU external read/write  --->  AXI-Lite    shared PF RAM
                       |                 DUT          (one JVS model)
                       |                  |
                       +--- request pulse-+-- response pulse --> PF
```

[The Rust runner](flow/src/main.rs) launches both executables in a fresh
directory on one simulation host. A private Unix stream carries [word transfers,
interrupts and lifecycle events](link/src/lib.rs). The two processes have no
instruction-to-cycle ratio. Relative timing and latency vary with host scheduling.

* [Terminus](iss/src/main.rs) loads the ELF into CPU RAM and executes instructions.
  [External accesses](iss/src/peripheral.rs) block only the hart. There is one
  outstanding word transfer. Interrupt messages may precede its reply. The
  hart thread injects those pulses into PLIC source 1. At WFI the hart can sleep
  until a notification arrives without issuing a dummy read.
* [The DPI bridge](dpi/src/transport.rs) uses background threads for connect,
  receive and transmit. The [SV agent](tb/hart_agent.svh) polls a local queue
  and independently samples request pulses. All DPI arguments and results are
  integers. Full queues, invalid frames and disconnects fail the run.
* Firmware accesses to the PF aperture use the same JarvisUK memory object
  that [PF software](tb/pf_control.svh) allocates and accesses. CPU RAM remains
  private. Memory accesses here are functional. The DMA master stays idle.
  This setup cannot measure fabric latency, cache effects or DMA bandwidth.
* Only a test requests termination at an observed WFI. The ISS acknowledges
  termination. An idle hart alone cannot pass a test. The runner bounds wall
  time, stops both process groups on failure and removes the socket.

## Scenarios

| Test | Checks |
|---|---|
| [boot](tb/boot_test.svh) | Real ELF reads channel count, closes both windows and publishes Ready. PF continues issuing transactions while the hart sleeps. No channel opens. |
| [control](tb/control_test.svh) | Two requests share one wake. A single response slot forces the second to wait for space. Monitor checks cursor order and response content at the actual notification. Request slots wrap. Further requests report InvalidFunction and NoResources. An empty wake has no effects. |
| [permissions](tb/permissions_test.svh) | Independent stimulus without an ISS. Checks denied writes, both bootstrap halves, configuration freeze, event status, channel rebinding, Admin write permission, DMA reset retention and cold reset. |

All cases check AXI response stability under backpressure and reject unexpected
DMA activity. The testbench assumes trusted PF access, one hart, common clocks
and the default PF address space. It does not exercise live reset drain.

## Reproduce

Initialize the pinned Veryl helper. Use stable Rust for contract generation
and a nightly with rust-src for the reference build. Set `PDMA_FW_TOOLCHAIN`
to choose the latter. The build and simulation hosts need a compatible Linux
ISA. The DPI archive links on the simulation host. The compiler environment
must supply the pinned JarvisUK checkout through `JVSUK_HOME`. See the
[shared flow](../../tools/rtl-flow/flows.md).

Run preparation on the build host. Run compilation and simulation on the
simulation host with access to the images directory. Each invocation needs
a fresh output directory. The three scenarios can run in parallel.

```bash
export GIT_MASTER=1
mkdir -p .run
run=$(mktemp -d .run/managed.XXXXXXXX)
flow=verification/subsystem/flow
bash "$flow/prepare.sh" "$run/images"
bash "$flow/compile.sh" "$run/images" "$run/build"
for test in boot control permissions; do
    bash "$flow/run.sh" "$run/images" "$run/build" "$run/$test" "$test"
done
```

The harness checks the software and hardware inputs before and after running.
Success requires a scenario marker, zero UVM errors and fatals, successful
process exits and an ISS marker when applicable. See `compile.log`, `rtl.log`
and `iss.log`. The default wall timeout is 120 seconds per scenario. Set
`PDMA_SUBSYSTEM_TIMEOUT` to adjust it.

For local checks run `cargo +nightly test --manifest-path verification/subsystem/Cargo.toml --workspace --locked`
and `cargo test --manifest-path firmware/Cargo.toml --locked`.
The pinned Terminus loader visits every ELF program header. The [image adapter](iss/src/image.rs)
loads only PT_LOAD segments and verifies the entry point, so an attributes
header at address zero never becomes a write to platform memory.
