`include "subsystem_binding.svh"

// Only the platform owns address decoding. The CPU sends absolute byte addresses.
// Host and CPU have separate, fixed permissions.
interface subsystem_bus(input logic clk);
    bit rst_n;
    wire request_irq, response_irq, event_irq, control_enabled;
    wire [31:0] address_space, pasid;
    wire gate, fatal, fatal_irq;
    wire [1:0] opened, irq;
    wire [31:0] owner [2];
    `PDMA_REGISTER_INTERFACE admin();
    `PDMA_REGISTER_INTERFACE firmware();
    `PDMA_REGISTER_INTERFACE pf();
    `PDMA_MEMORY_INTERFACE memory();

    typedef virtual `PDMA_REGISTER_INTERFACE port_t;
    typedef logic [31:0] word_t;

    task automatic idle(port_t bus);
        bus.awvalid = 0;
        bus.awaddr = 0;
        bus.awprot = 0;
        bus.awid = 0;
        bus.wvalid = 0;
        bus.wdata = 0;
        bus.wstrb = '1;
        bus.bready = 0;
        bus.arvalid = 0;
        bus.araddr = 0;
        bus.arprot = 0;
        bus.arid = 0;
        bus.rready = 0;
    endtask

    // Drive away from the sampling edge. Exercise backpressure on both
    // response channels. An absent or unknown response cannot pass.
    task automatic transfer(port_t bus, bit writing, word_t address,
                            word_t data, output word_t result, input bit reject = 0);
        logic [1:0] status;
        @(negedge clk);
        result = '0;
        if (writing) begin
            bus.awvalid = 1;
            bus.awaddr = address;
            bus.wvalid = 1;
            bus.wdata = data;
            fork
                begin
                    do @(posedge clk); while (bus.awready !== 1);
                    @(negedge clk);
                    bus.awvalid = 0;
                end
                begin
                    do @(posedge clk); while (bus.wready !== 1);
                    @(negedge clk);
                    bus.wvalid = 0;
                end
            join
            do @(posedge clk); while (bus.bvalid !== 1);
            status = bus.bresp;
            @(negedge clk);
            bus.bready = 1;
            @(posedge clk);
            if (bus.bvalid !== 1 || status !== bus.bresp) $fatal(1, "B changed while stalled");
            @(negedge clk);
            bus.bready = 0;
        end else begin
            bus.arvalid = 1;
            bus.araddr = address;
            do @(posedge clk); while (bus.arready !== 1);
            @(negedge clk);
            bus.arvalid = 0;
            do @(posedge clk); while (bus.rvalid !== 1);
            result = bus.rdata;
            status = bus.rresp;
            @(negedge clk);
            bus.rready = 1;
            @(posedge clk);
            if (bus.rvalid !== 1 || status !== bus.rresp || result !== bus.rdata)
                $fatal(1, "R changed while stalled");
            @(negedge clk);
            bus.rready = 0;
        end
        if ($isunknown({result, status}) || status[1] != reject || (!reject && status != 0))
            $fatal(1, "unexpected AXI response addr=%h write=%b status=%b data=%h", address, writing, status, result);
    endtask

    // A booting subsystem must not issue work or require a memory response.
    initial begin
        memory.arready = 0;
        memory.awready = 0;
        memory.wready = 0;
        memory.rvalid = 0;
        memory.bvalid = 0;
        memory.rid = 0;
        memory.rdata = 0;
        memory.rresp = memory.rresp.first();
        memory.rlast = 0;
        memory.ruser = 0;
        memory.bid = 0;
        memory.bresp = memory.bresp.first();
        memory.buser = 0;
    end
    always @(posedge clk) if (rst_n) begin
        if ({memory.arvalid, memory.awvalid, memory.wvalid, event_irq, fatal, fatal_irq, irq} !== '0)
            $fatal(1, "Unexpected DMA activity at boot");
    end
endinterface
