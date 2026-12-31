# DMA verification components

[Standalone DMA](dma/README.md) and the [managed subsystem](subsystem/README.md)
are independent benches. Both compile [pdma_vip_pkg](dma_vip/package.sv).
Neither bench imports the other's environment or tests.

| Owner | Responsibility |
|---|---|
| [dma_vip](dma_vip/) | Clock groups and reset sequencing, Work-port register access, AXI memory responder, memory policy, per-channel command and event rings, IRQ service, software tasks, result checks and passive [payload measurements](dma_vip/checking/performance.svh) |
| [dma/env](dma/env/) | DMA integration, device reset, fatal IRQ and functional coverage |
| [subsystem/env](subsystem/env/) | Shared PF memory, Function and PASID routing, control rings, management buses, hart communication and mailbox service |
| Each bench's `tb/` and `tests/` | Physical connections and compile-time profile in `tb/`. Stimulus, scenario checks and test-specific policy in `tests/` |

## Reuse in a bench

1. Select the DUT configuration in `configuration.svh` on the bench's include
   path. Set `PDMA_VIP_ROOT` to the shared source directory. Load
   [amba.f](dma_vip/amba.f) with the [pinned dependencies](dma_vip/dependencies/README.md).
2. Compile the generated `pdma_contract_records` package for that integration,
   then [package.f](dma_vip/package.f) for the UVM register model and VIP.
   The bench binds the AXI pins using [bindings](dma_vip/bindings/).
3. Supply a memory backing and allocator. Share the same memory view between
   the AXI responder and software. Connect each [channel](dma_vip/channel_env.svh)
   to its register block and interrupt line.
4. Request a task flow from that channel and supply the observation port.
   A channel owns its rings. A task retains its buffers through checking.
   If a reset cancels work, the environment that owns reset must wait for
   completion before calling `retire_after_reset()`. The standalone
   [device environment](dma/env/device_env.svh) implements this in `cancel()`.
