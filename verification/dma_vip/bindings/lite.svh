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
