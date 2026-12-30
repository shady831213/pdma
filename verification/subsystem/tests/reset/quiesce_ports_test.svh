// No CPU is running. Make each missing beat or held response the last
// remaining obligation in turn, so that one port cannot hide another.
class quiesce_ports_test extends management_test;
    `uvm_component_utils(quiesce_ports_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task blocked();
        repeat(64) begin
            @(posedge bus.clk);
            if(bus.quiesce_ack!==0) `uvm_fatal("QUIESCE","Abandoned a live register transaction")
        end
        @(negedge bus.clk);
    endtask

    local task split_write(virtual `PDMA_REGISTER_INTERFACE port_, word_t addr, bit address_first);
        @(negedge bus.clk);
        bus.quiesce_req=1;
        port_.awaddr=addr;
        port_.wdata=1;
        port_.awvalid=address_first;
        port_.wvalid=!address_first;
        @(posedge bus.clk);
        if((address_first ? port_.awready : port_.wready)!==1)
            `uvm_fatal("QUIESCE","No half-write at the stop boundary")
        @(negedge bus.clk);
        port_.awvalid=0;
        port_.wvalid=0;
        blocked();
        if(port_.bvalid!==0 || (address_first ? port_.awready : port_.wready)!==0)
            `uvm_fatal("QUIESCE","Replied without the missing half or admitted a new request")
        port_.awvalid=!address_first;
        port_.wvalid=address_first;
        do @(posedge bus.clk); while((address_first ? port_.wready : port_.awready)!==1);
        @(negedge bus.clk);
        port_.awvalid=0;
        port_.wvalid=0;
        wait(port_.bvalid===1);
        blocked();
        if(port_.bvalid!==1 || port_.bresp!==2'b10 || {bus.gate,bus.request_irq}!=='0)
            `uvm_fatal("QUIESCE","Late write modified state or lost its error response")
        port_.bready=1;
        @(negedge bus.clk);
        port_.bready=0;
        await_quiescence();
        power_on();
    endtask

    local task stalled_read();
        // A second AR has already been offered when the first R stalls.
        @(negedge bus.clk);
        bus.admin.araddr=pdma_rtl_DmaRegistersLayout::discovery_offset(CHANNELS)
                          + pdma_rtl_DmaDiscoveryLayout::CHANNEL_NUM_OFFSET;
        bus.admin.arvalid=1;
        do @(posedge bus.clk); while(bus.admin.arready!==1);
        @(negedge bus.clk);
        bus.admin.arvalid=0;
        wait(bus.admin.rvalid===1);
        @(negedge bus.clk);
        bus.admin.arvalid=1;
        bus.quiesce_req=1;
        @(posedge bus.clk);
        if(bus.admin.arready!==0) `uvm_fatal("QUIESCE","Missing stalled AR")
        blocked();
        if(bus.admin.rvalid!==1 || bus.admin.rdata!==CHANNELS || bus.admin.rresp!==0)
            `uvm_fatal("QUIESCE","Committed R changed under stop")
        bus.admin.rready=1;
        @(negedge bus.clk);
        bus.admin.rready=0;
        do @(posedge bus.clk); while(bus.admin.arready!==1);
        @(negedge bus.clk);
        bus.admin.arvalid=0;
        wait(bus.admin.rvalid===1);
        blocked();
        if(bus.admin.rvalid!==1 || bus.admin.rdata!==CHANNELS || bus.admin.rresp!==0)
            `uvm_fatal("QUIESCE","Lost the held read")
        bus.admin.rready=1;
        @(negedge bus.clk);
        bus.admin.rready=0;
        await_quiescence();
        // Even premature withdrawal must never reopen the old session.
        @(negedge bus.clk);
        bus.quiesce_req=0;
        repeat(10) @(posedge bus.clk);
        power_on();
    endtask

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        split_write(bus.firmware,WORK_WRITE_ENABLE_OFFSET,1);
        split_write(bus.pf,CONTROL+REQUEST_OFFSET,0);
        stalled_read();
        check_permissions();
        $display("PDMA_QUIESCE_PORTS_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
