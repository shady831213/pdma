// The snapshot supplies the two concrete interface types emitted by Veryl.
`include "configuration.svh"
`PDMA_CFG_INTERFACE cfg();
`PDMA_MEMORY_INTERFACE memory();

`ifndef PDMA_HAS_AWATOP
assign control.awatop = '0;
`endif
pdma_rtl_DmaConfigured integration (
    .reg_clk(control.reg_clk), .reg_rst_n(control.reg_rst_n),
    .core_clk(control.core_clk), .core_rst_n(control.core_rst_n),
    .bus_clk(control.bus_clk), .bus_rst_n(control.bus_rst_n),
    .timer_available(control.timer_available), .timer_value(control.timer_value),
    .maint_valid(control.maint_valid), .maint_abort(control.maint_abort),
    .maint_context(control.maint_context), .maint_channels(control.maint_channels),
    .maint_ready(control.maint_ready), .maint_status(control.maint_status),
    .maint_failed(control.maint_failed), .cfg(cfg), .memory(memory),
`ifdef PDMA_HAS_AWATOP
    .awatop(control.awatop),
`endif
    .irq(control.irq), .fatal_irq(control.fatal_irq), .fatal(control.fatal)
);
