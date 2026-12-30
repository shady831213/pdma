// Drive the two software-facing management ports directly. An independent
// sink counts each pulse on the receiving clock, including while B stalls.
class publication_test extends management_test;
    `uvm_component_utils(publication_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task requests(int count);
        word_t data;
        for(int i=1;i<=count;i++) begin
            bus.transfer(bus.pf,1,CONTROL+REQUEST_OFFSET,1,data);
            if(bus.request_pulses!=i)
                `uvm_fatal("PUBLICATION","Request write returned before exactly one Admin delivery")
        end
    endtask

    local task responses(int count);
        word_t data;
        for(int i=1;i<=count;i++) begin
            bus.transfer(bus.firmware,1,CONTROL+NOTIFICATION_RESPONSE_OFFSET,1,data);
            if(bus.response_pulses!=i)
                `uvm_fatal("PUBLICATION","Response write returned before exactly one Work delivery")
        end
    endtask

    // The pulse is already being offered to Work. Stop before its
    // acknowledgement has made the round trip, and hold the CPU reply.
    local task stop_during_delivery(int expected);
        @(negedge bus.admin_clk);
        bus.firmware.awaddr=CONTROL+NOTIFICATION_RESPONSE_OFFSET;
        bus.firmware.wdata=1;
        bus.firmware.awvalid=1;
        bus.firmware.wvalid=1;
        fork
            begin
                do @(posedge bus.admin_clk); while(bus.firmware.awready!==1);
                @(negedge bus.admin_clk);
                bus.firmware.awvalid=0;
            end
            begin
                do @(posedge bus.admin_clk); while(bus.firmware.wready!==1);
                @(negedge bus.admin_clk);
                bus.firmware.wvalid=0;
            end
            begin
                @(posedge bus.response_irq);
                if(bus.firmware.bvalid!==0)
                    `uvm_fatal("PUBLICATION","CPU reply preceded the destination handshake")
                bus.quiesce_req=1;
            end
        join
        wait(bus.firmware.bvalid===1);
        repeat(64) begin
            @(posedge bus.admin_clk);
            if(bus.quiesce_ack!==0 || bus.firmware.bvalid!==1 || bus.firmware.bresp!==0)
                `uvm_fatal("PUBLICATION","Stop dropped or cancelled a committed notification")
        end
        @(negedge bus.admin_clk);
        bus.firmware.bready=1;
        @(negedge bus.admin_clk);
        bus.firmware.bready=0;
        await_quiescence();
        if(bus.response_pulses!=expected || bus.request_pulses!=expected-1)
            `uvm_fatal("PUBLICATION","Incorrect delivery count after quiesce")
    endtask

    task main_phase(uvm_phase phase);
        int count=16;
        phase.raise_objection(this);
        fork
            requests(count);
            responses(count);
        join
        stop_during_delivery(count+1);
        power_on();
        if(bus.response_pulses || bus.request_pulses)
            `uvm_fatal("PUBLICATION","Previous notification survived physical reset")
        requests(1);
        responses(1);
        $display("PDMA_PUBLICATION_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
