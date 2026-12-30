module subsystem_work_master(svt_axi_if host_bus, interface cfg, input wire reg_clk, reg_rst_n);
    initial if ($bits(cfg.wdata)!=`PDMA_REGISTER_BITS) $fatal(1,"Work AXI profile mismatch");
    `include "bindings/lite.svh"
endmodule

module subsystem_memory(svt_axi_if memory_bus, interface memory,
        input wire [31:0] ar_function, aw_function);
    initial if ($bits(memory.wdata)!=`PDMA_MEMORY_BITS || $bits(memory.arid)!=`PDMA_ID_BITS)
        $fatal(1,"Memory AXI profile mismatch");
    // Reference-platform translation only. The original DMA address must
    // fit the board aperture. Bus checks reject aliases before truncation.
    assign memory_bus.slave_if[0].araddr={ar_function,memory.araddr[31:0]};
    assign memory_bus.slave_if[0].awaddr={aw_function,memory.awaddr[31:0]};
    `include "bindings/memory.svh"
endmodule
