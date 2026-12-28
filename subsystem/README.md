# Managed peripheral RTL

`pdma_subsystem` is a separate Veryl package. [ManagementRegisters](src/management/registers.veryl)
provides independent PF and firmware AXI4-Lite endpoints. It owns boot status
and privileged Admin write permission. Each [window](src/management/window.veryl)
owns its binding and open bit. [ControlRegisters](src/management/control.veryl)
owns PF bootstrap, publication, memory attributes, retained event error
and three one-cycle doorbell outputs. The PF and firmware interrupt controllers
must retain pending notifications. All queue state lives in shared memory.

The [reference composition](../integration/subsystem/managed_reference.veryl)
connects the Admin write gate to `pdma_rtl::ManagedDma`. Work stays idle.
A downstream Function gate must enforce the window outputs. The platform
authenticates the PF and supplies identity and memory routing. Use 32-bit
AXI4-Lite with byte addresses in a common clock domain. The platform supplies
protocol and clock adaptation where necessary. See the
[architecture](../docs/rtl/subsystem.md).

From here, run `GIT_MASTER=1 bash ../tools/rtl-flow/veryl.sh build`. The
manifest selects the reference through a separate application source root.
Keep both shared cell packages pinned explicitly. With this compiler the
transitive RAM provider alone can fail during generic SV emission. Use the
[subsystem regression](../verification/subsystem/README.md) to verify a new pin.
