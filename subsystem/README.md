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
DMA address USER against the retained owner. Each address stream uses its own
[MemoryIdentity](src/memory/identity.veryl) to hold the Function and access
decision from first offer through handshake. This includes denied accesses.
Reject an out-of-range Function before narrowing its ID. Sample `memory_ar_function` with
AR and `memory_aw_function` with AW. Keep the requester's memory mapping live
through the last response. The platform translates the address and routes
`irq[function][channel]` to its interrupt controller. A closed Work window
still has an owner. Rebind only after reset has drained the old channel.
Device fatal remains a separate firmware interrupt.

The platform holds `quiesce_req` through physical reset. Each
[register aperture](src/reset/register_port.veryl) finishes previously offered
beats and returns its responses. DMA separately stops issue and drains memory.
Only their combined acknowledgement permits physical reset. The platform must
also account for traffic outside the reference boundary, including CPU accesses.
See the [reset sequence](../model/modeling/docs/reset.md#managed-partial-reset-sequence).

Use 32-bit AXI4-Lite with byte addresses in a common clock domain. The platform supplies
protocol and clock adaptation where necessary. See the
[architecture](../docs/rtl/subsystem.md).

From here, run `GIT_MASTER=1 bash ../tools/rtl-flow/veryl.sh build`. The
manifest selects the reference through a separate application source root.
Run `GIT_MASTER=1 bash ../tools/rtl-flow/veryl.sh test` for
[Function routing](src/tests/function_routing.veryl),
[Context maintenance](src/tests/context_table.veryl),
[stalled memory identity](src/tests/memory_identity.veryl) and
[register drain](src/tests/quiesce_port.veryl).
Keep both shared cell packages pinned explicitly. With this compiler the
transitive RAM provider alone can fail during generic SV emission. Use the
[subsystem regression](../verification/subsystem/README.md) to verify a new pin.
