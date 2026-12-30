module subsystem_axi(svt_axi_if host_bus, svt_axi_if memory_bus,
        interface cfg, interface memory, input wire reg_clk, reg_rst_n,
        input wire [31:0] ar_function, aw_function);
    initial begin
        if ($bits(cfg.wdata)!=`PDMA_REGISTER_BITS || $bits(memory.wdata)!=`PDMA_MEMORY_BITS ||
            $bits(memory.arid)!=`PDMA_ID_BITS) $fatal(1,"Reference AXI profile mismatch");
    end
    `include "bindings/lite.svh"
    // Reference-platform translation only. The original DMA address must
    // fit the board aperture. Bus checks reject aliases before truncation.
    assign memory_bus.slave_if[0].araddr={ar_function,memory.araddr[31:0]};
    assign memory_bus.slave_if[0].awaddr={aw_function,memory.awaddr[31:0]};
    `include "bindings/memory.svh"
endmodule
