// The snapshot supplies the two concrete interface types emitted by Veryl.
`include "configuration.svh"
`PDMA_CFG_INTERFACE cfg();
`ifdef PDMA_SPLIT_CFG
`PDMA_ADMIN_CFG_INTERFACE admin_cfg();
`endif
`PDMA_MEMORY_INTERFACE memory();

`ifndef PDMA_HAS_AWATOP
assign control.awatop = '0;
`endif
pdma_rtl_DmaConfigured integration (
`ifdef PDMA_SPLIT_CFG
    .admin_work_write_enable(control.admin_work_write_enable),
    .work_clk(control.reg_clk), .work_rst_n(control.reg_rst_n), .work_cfg(cfg),
    .admin_clk(control.admin_clk), .admin_rst_n(control.admin_rst_n), .admin_cfg(admin_cfg),
`else
    .reg_clk(control.reg_clk), .reg_rst_n(control.reg_rst_n), .cfg(cfg),
`endif
    .core_clk(control.core_clk), .core_rst_n(control.core_rst_n),
    .bus_clk(control.bus_clk), .bus_rst_n(control.bus_rst_n),
    .timer_available(control.timer_available), .timer_value(control.timer_value),
    .maint_valid(control.maint_valid), .maint_abort(control.maint_abort),
    .maint_context(control.maint_context), .maint_channels(control.maint_channels),
    .maint_ready(control.maint_ready), .maint_status(control.maint_status),
    .maint_failed(control.maint_failed), .memory(memory),
`ifdef PDMA_HAS_AWATOP
    .awatop(control.awatop),
`endif
    .irq(control.irq), .fatal_irq(control.fatal_irq), .fatal(control.fatal)
);
