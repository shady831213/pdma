module subsystem_axi(svt_axi_if host_bus, svt_axi_if memory_bus,
        interface cfg, interface memory, input wire reg_clk, reg_rst_n);
    initial begin
        if ($bits(cfg.wdata)!=`PDMA_REGISTER_BITS || $bits(memory.wdata)!=`PDMA_MEMORY_BITS ||
            $bits(memory.arid)!=`PDMA_ID_BITS) $fatal(1,"Reference AXI profile mismatch");
    end
    `include "bindings/lite.svh"
    `include "bindings/memory.svh"
endmodule
