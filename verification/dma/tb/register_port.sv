// Physical pins and custody assertions for one AXI-Lite clock domain.
module pdma_register_port_binding(input wire reg_clk, reg_rst_n, core_clk, core_rst_n,
    svt_axi_if host_bus, interface cfg, interface source_port, interface target_port);
    import common_cell_ready_valid_properties::held_until_accepted;
    register_request: assert property (held_until_accepted(reg_clk, reg_rst_n,
        source_port.request_valid, source_port.request_ready,
        source_port.request)) else $fatal(1, "register_request changed while stalled");
`ifndef PDMA_CDC_LATENCY_STRESS
    // In the fixed-depth digital synchronizers the bank acknowledges the
    // request before launching its response. Dispatch waits for that response.
    nominal_register_credit: assert property (@(posedge reg_clk) disable iff(!reg_rst_n)
        source_port.request_valid |-> source_port.request_ready)
        else $fatal(1,"DMA_LATE_REGISTER_CREDIT");
`endif
    register_response: assert property (held_until_accepted(reg_clk, reg_rst_n,
        source_port.response_valid, source_port.response_ready,
        source_port.response)) else $fatal(1, "register_response changed while stalled");
    // The frontend reserves its AXI response slot when it dispatches. A
    // pending B/R on the external bus cannot backpressure this internal return.
    reserved_register_response: assert property (@(posedge reg_clk) disable iff(!reg_rst_n)
        source_port.response_valid |-> source_port.response_ready)
        else $fatal(1,"DMA_UNRESERVED_REGISTER_RESPONSE");
    // Only one internal MMIO operation can be live. Its request arrives
    // after synchronized reset release and after the previous response left.
    available_register_bank: assert property (@(posedge core_clk) disable iff(!core_rst_n)
        target_port.request_valid |-> target_port.request_ready)
        else $fatal(1,"DMA_BUSY_REGISTER_BANK");
    assign cfg.awaddr=host_bus.master_if[0].awaddr;
    // AXI4-Lite has no transaction IDs. Tie off the optional ID fields
    // present on the generic RTL interface so responses carry a known zero.
    assign cfg.awid='0;
    lite_write_response_id: assert property (@(posedge reg_clk) disable iff(!reg_rst_n)
        cfg.bvalid |-> cfg.bid==='0) else $fatal(1,"DMA_LITE_BID");
    assign cfg.awprot=host_bus.master_if[0].awprot;
    assign cfg.awvalid=host_bus.master_if[0].awvalid;
    assign host_bus.master_if[0].awready=cfg.awready;
    assign cfg.wdata=host_bus.master_if[0].wdata;
    assign cfg.wstrb=host_bus.master_if[0].wstrb;
    assign cfg.wvalid=host_bus.master_if[0].wvalid;
    assign host_bus.master_if[0].wready=cfg.wready;
    assign host_bus.master_if[0].bresp=cfg.bresp;
    assign host_bus.master_if[0].bvalid=cfg.bvalid;
    assign cfg.bready=host_bus.master_if[0].bready;
    assign cfg.araddr=host_bus.master_if[0].araddr;
    assign cfg.arid='0;
    lite_read_response_id: assert property (@(posedge reg_clk) disable iff(!reg_rst_n)
        cfg.rvalid |-> cfg.rid==='0) else $fatal(1,"DMA_LITE_RID");
    assign cfg.arprot=host_bus.master_if[0].arprot;
    assign cfg.arvalid=host_bus.master_if[0].arvalid;
    assign host_bus.master_if[0].arready=cfg.arready;
    assign host_bus.master_if[0].rdata=cfg.rdata;
    assign host_bus.master_if[0].rresp=cfg.rresp;
    assign host_bus.master_if[0].rvalid=cfg.rvalid;
    assign cfg.rready=host_bus.master_if[0].rready;
endmodule
