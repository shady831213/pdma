# Managed peripheral RTL

`pdma_subsystem` is a separate Veryl package. [ManagementRegisters](src/management/registers.veryl)
provides independent PF and firmware AXI4-Lite endpoints. It owns boot status
and privileged Admin write permission. Each [window](src/management/window.veryl)
owns its binding and open bit. [ControlRegisters](src/management/control.veryl)
owns PF bootstrap, publication, memory attributes, retained event error
and three one-cycle doorbell outputs. The PF and firmware interrupt controllers
must retain pending notifications. All queue state lives in shared memory.

The [reference composition](../integration/subsystem/managed_reference.veryl)
connects the Admin write gate to `pdma_rtl::ManagedDma`. The [Work gate](src/management/work.veryl)
checks the channel grant on each read and write address. The platform
authenticates the requester and holds `work_ar_function` with AR and
`work_aw_function` with AW through their respective handshakes on `work_cfg`.
A single-PF integration ties both signals to zero. The interconnect must pair
W data with the correct AW, even when W arrives first. Closed and foreign
windows use the DMA's unmapped response. Quiesce the port and drain all
accepted accesses before changing ownership, including split writes.
Only the trusted PF may access the management port.

[FunctionRouting](src/management/routing.veryl) resolves the channel in each
DMA address USER against the retained owner. Sample `memory_ar_function` with
AR and `memory_aw_function` with AW. Keep the requester's memory mapping live
through the last response. The platform translates the address and routes
`irq[function][channel]` to its interrupt controller. A closed Work window
still has an owner. Rebind only after reset has drained the old channel.
Device fatal remains a separate firmware interrupt.

Use 32-bit
AXI4-Lite with byte addresses in a common clock domain. The platform supplies
protocol and clock adaptation where necessary. See the
[architecture](../docs/rtl/subsystem.md).

From here, run `GIT_MASTER=1 bash ../tools/rtl-flow/veryl.sh build`. The
manifest selects the reference through a separate application source root.
Run `GIT_MASTER=1 bash ../tools/rtl-flow/veryl.sh test` for the
[simultaneous read, write and IRQ routing test](src/tests/function_routing.veryl).
Keep both shared cell packages pinned explicitly. With this compiler the
transitive RAM provider alone can fail during generic SV emission. Use the
[subsystem regression](../verification/subsystem/README.md) to verify a new pin.
