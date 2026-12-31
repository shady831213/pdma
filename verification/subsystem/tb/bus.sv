`include "subsystem_binding.svh"

// Only the platform owns address decoding. The CPU sends absolute byte addresses.
// Host and CPU have separate, fixed permissions.
interface subsystem_bus(
    input logic work_clk, admin_clk, core_clk, bus_clk,
    input logic work_rst_n, admin_rst_n, core_rst_n, bus_rst_n
);
    bit quiesce_req;
    bit hold_pf_reply;
    wire quiesce_ack;
    bit rpc_waiting, rpc_done;
    int unsigned delivered;
    import "DPI-C" function void pdma_host_enable(input int unsigned enabled);
    wire request_irq, response_irq, event_irq, control_enabled;
    wire [31:0] address_space, pasid;
    wire gate, fatal, fatal_irq;
    wire [1:0] opened, irq [2];
    wire [31:0] memory_ar_function, memory_aw_function;
    wire pdma_subsystem_Context::Access ar_access,aw_access;
    // Reference board mapping. Capture each tuple in the VIP transaction at Ax handshake.
    wire [31:0] ar_space={!ar_access.allowed,9'b0,ar_access.pasid_valid,ar_access.pasid,memory_ar_function[0]};
    wire [31:0] aw_space={!aw_access.allowed,9'b0,aw_access.pasid_valid,aw_access.pasid,memory_aw_function[0]};
    typedef struct packed { bit[31:0] owner; bit tagged_space; bit[19:0] pasid; } grant_t;
    grant_t bindings[int unsigned];
    int unsigned denied_reads,denied_writes;

    typedef pdma_subsystem_Context::Access access_t;
    function automatic access_t expected_space(logic[31:0] selector,requester);
        access_t expected='0;
        if(`PDMA_CONTEXTS==0) expected.allowed=selector==0;
        else if(bindings.exists(selector) && bindings[selector].owner==requester) begin
            expected.allowed=1;
            expected.pasid_valid=bindings[selector].tagged_space;
            expected.pasid=bindings[selector].pasid;
        end
        return expected;
    endfunction
    // Driven from the grant requested by the scenario, independently of DUT owner.
    bit [31:0] expected_function [2];
    // Only an explicitly retained job may outlive closure of its Work window.
    bit [1:0] draining;
    wire [31:0] owner [2];
    `PDMA_REGISTER_INTERFACE admin();
    `PDMA_REGISTER_INTERFACE firmware();
    `PDMA_REGISTER_INTERFACE pf();
    `PDMA_REGISTER_INTERFACE work();
    `PDMA_MEMORY_INTERFACE memory();

    always @(admin_rst_n or control_enabled or address_space or pasid)
        pdma_host_enable(admin_rst_n===1 && control_enabled===1 && address_space===0 && pasid===0);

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
        // This BFM drives PF management or one of the two CPU ports.
        // Work transactions are driven by the AXI VIP.
        bit host = bus == pf;
        if (!host && bus != firmware && bus != admin) $fatal(1,"Invalid management BFM port");
        @(negedge (host ? work_clk : admin_clk));
        result = '0;
        if (writing) begin
            bus.awvalid = 1;
            bus.awaddr = address;
            bus.wvalid = 1;
            bus.wdata = data;
            fork
                begin
                    do @(posedge (host ? work_clk : admin_clk)); while (bus.awready !== 1);
                    @(negedge (host ? work_clk : admin_clk));
                    bus.awvalid = 0;
                end
                begin
                    do @(posedge (host ? work_clk : admin_clk)); while (bus.wready !== 1);
                    @(negedge (host ? work_clk : admin_clk));
                    bus.wvalid = 0;
                end
            join
            do @(posedge (host ? work_clk : admin_clk)); while (bus.bvalid !== 1);
            status = bus.bresp;
            while (host && hold_pf_reply) begin
                @(posedge work_clk);
                if (bus.bready !== 0 || bus.bvalid !== 1 || bus.bresp !== status)
                    $fatal(1, "Stalled PF write response changed");
            end
            @(negedge (host ? work_clk : admin_clk));
            bus.bready = 1;
            @(posedge (host ? work_clk : admin_clk));
            if (bus.bvalid !== 1 || status !== bus.bresp) $fatal(1, "B changed while stalled");
            @(negedge (host ? work_clk : admin_clk));
            bus.bready = 0;
        end else begin
            bus.arvalid = 1;
            bus.araddr = address;
            do @(posedge (host ? work_clk : admin_clk)); while (bus.arready !== 1);
            @(negedge (host ? work_clk : admin_clk));
            bus.arvalid = 0;
            do @(posedge (host ? work_clk : admin_clk)); while (bus.rvalid !== 1);
            result = bus.rdata;
            status = bus.rresp;
            @(negedge (host ? work_clk : admin_clk));
            bus.rready = 1;
            @(posedge (host ? work_clk : admin_clk));
            if (bus.rvalid !== 1 || status !== bus.rresp || result !== bus.rdata)
                $fatal(1, "R changed while stalled");
            @(negedge (host ? work_clk : admin_clk));
            bus.rready = 0;
        end
        if ($isunknown({result, status}) || status[1] != reject || (!reject && status != 0))
            $fatal(1, "unexpected AXI response addr=%h write=%b status=%b data=%h", address, writing, status, result);
    endtask

    // Platform authentication accompanies each address, independently of W.
    wire [31:0] work_ar_function, work_aw_function;
    wire work_read_contention, work_write_contention;
    wire [1:0] work_crossed;
    bit work_active, expect_dma_failure;
    int unsigned request_pulses, response_pulses, event_pulses;
    function automatic bit authorized(logic[34:0] user,logic[63:0] addr,logic[31:0] requester);
        logic[2:0] ch=user[34:32];
        return !$isunknown({user,addr,requester}) && ch<$bits(opened) && (opened[ch]===1 || draining[ch]) &&
            owner[ch]===requester && requester==expected_function[ch] && requester<$size(irq) &&
            addr[63:32]==0;
    endfunction

    `include "tb/quiesce_check.svh"

    // Compare against the scenario's grant on first offer. Until acceptance
    // the assertions below check it on every cycle, even if a new grant is published.
    bit ar_stalled, aw_stalled;
    always @(posedge bus_clk) begin
        ar_stalled <= bus_rst_n && memory.arvalid && !memory.arready;
        aw_stalled <= bus_rst_n && memory.awvalid && !memory.awready;
    end
    assert property (@(posedge bus_clk) disable iff (!bus_rst_n)
        memory.arvalid && !memory.arready |=> memory.arvalid &&
            $stable({memory.arid,memory.aruser,memory.araddr,memory_ar_function,ar_access}))
        else $fatal(1,"AR address or identity changed under backpressure");
    assert property (@(posedge bus_clk) disable iff (!bus_rst_n)
        memory.awvalid && !memory.awready |=> memory.awvalid &&
            $stable({memory.awid,memory.awuser,memory.awaddr,memory_aw_function,aw_access}))
        else $fatal(1,"AW address or identity changed under backpressure");

    always @(posedge admin_clk) if (!admin_rst_n) begin
        request_pulses=0;
    end else begin
        if ($isunknown(request_irq)) $fatal(1,"Unknown Admin notification");
        if (request_irq) request_pulses++;
    end
    always @(posedge work_clk) if (!work_rst_n) begin
        response_pulses=0;
        event_pulses=0;
    end else begin
        if ($isunknown({response_irq,event_irq}) || (!expect_dma_failure && event_irq))
            $fatal(1,"Unexpected PF notification");
        if (response_irq) response_pulses++;
        if (event_irq) event_pulses++;
    end
    always @(posedge core_clk) if (core_rst_n) begin
        if ($isunknown({fatal,fatal_irq}) || (fatal_irq && !fatal) ||
            (!expect_dma_failure && (fatal || fatal_irq))) $fatal(1,"Unexpected fatal status");
        if (!work_active && {irq[0],irq[1]} !== '0)
            $fatal(1,"IRQ active outside granted workload");
        foreach(owner[ch]) if(draining[ch] && owner[ch]!==expected_function[ch])
            $fatal(1,"Owner changed before drain completed on channel %0d",ch);
        foreach(irq[f]) for(int ch=0;ch<$bits(opened);ch++)
            if ($isunknown(irq[f][ch]) || (irq[f][ch] && (owner[ch]!==f || expected_function[ch]!=f)))
                $fatal(1,"IRQ to wrong Function f=%0d channel=%0d",f,ch);
    end
    always @(posedge bus_clk) if (bus_rst_n) begin
        if (!work_active && {memory.arvalid,memory.awvalid,memory.wvalid} !== '0)
            $fatal(1,"DMA active outside granted workload");
        if (memory.arvalid && !ar_stalled &&
            ar_access!==expected_space(memory.aruser[31:0],memory_ar_function))
            $fatal(1,"AR context binding mismatch");
        if (memory.awvalid && !aw_stalled &&
            aw_access!==expected_space(memory.awuser[31:0],memory_aw_function))
            $fatal(1,"AW context binding mismatch");
        if (memory.arvalid && memory.arready && !ar_access.allowed) denied_reads++;
        if (memory.awvalid && memory.awready && !aw_access.allowed) denied_writes++;
        if (memory.arvalid && !authorized(memory.aruser,memory.araddr,memory_ar_function)) $fatal(1,"Read without grant");
        if (memory.awvalid && !authorized(memory.awuser,memory.awaddr,memory_aw_function)) $fatal(1,"Write without grant");
    end
endinterface
