// Exercise the actual request pulse, external interrupt, ISR and PF memory.
class control_test extends firmware_test;
    `uvm_component_utils(control_test)
    localparam longint unsigned TAG=64'hfeec_1020_ab00_0001;
    local pf_control pf;
    local int unsigned notifications;
    local ControlResponse_t reported_response;

    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction

    // Sample memory at notification, not after the CPU has gone back to sleep.
    // Consumption releases command space before the actual result is ready.
    local task monitor_responses();
        forever begin
            @(posedge bus.work_clk);
            if($isunknown(bus.response_irq)) `uvm_fatal("IRQ","Unknown PF notification")
            if(bus.response_irq) begin
                notifications++;
                if(pf.consumed()!=(notifications+1)/2 || pf.produced()!=notifications/2)
                    `uvm_fatal("ORDER","Doorbell and published cursors disagree")
                if(notifications%2==0) reported_response=pf.peek();
            end
        end
    endtask

    local task check_response(int unsigned seq, int unsigned status, int unsigned channel);
        longint unsigned id=TAG+seq-1;
        pf.notify_firmware();
        wait(notifications>=2*seq);
        if(ControlResponse_get_id(reported_response)!==id ||
            ControlResponse_get_context(reported_response)!==~id[31:0] ||
            ControlResponse_get_status(reported_response)!==status ||
            ControlResponse_get_channel(reported_response)!==channel)
            `uvm_fatal("RESPONSE","Incorrect command identity or result at PF IRQ")
        wait(cpu.sleeps>=seq+1);
        if(cpu.requests!=seq || notifications!=2*seq || pf.consumed()!=seq ||
           pf.produced()!=seq || pf.peek()!==reported_response)
            `uvm_fatal("PRESSURE","Extra notification, overwritten response or early consumption")
        pf.consume();
    endtask

    task main_phase(uvm_phase phase);
        word_t data;
        phase.raise_objection(this);
        pf=new(bus,platform.pf.memory,platform.pf.allocator);
        fork monitor_responses(); join_none
        boot_hart();
        pf.publish();
        // Two submissions share one wake. The first result fills the ring.
        pf.submit(TAG);
        pf.submit(TAG+1);
        check_response(1,CONTROLRESPONSE_STATUS_SUCCESS,0);
        if(bus.opened!==2'b01) `uvm_fatal("ACQUIRE","Second channel granted before space returned")
        // No new command here. The PF advertises the freed response slot.
        check_response(2,CONTROLRESPONSE_STATUS_SUCCESS,1);
        for(int i=0;i<CHANNELS;i++) begin
            bus.transfer(bus.pf,0,window(i)+STATUS_READY_OFFSET,0,data);
            if(data!==1 || bus.owner[i]!==0) `uvm_fatal("ACQUIRE","PF grant missing")
        end
        // Wrap command slots and exercise two independent error returns.
        pf.submit(TAG+2,7);
        check_response(3,CONTROLRESPONSE_STATUS_INVALIDFUNCTION,0);
        pf.submit(TAG+3);
        check_response(4,CONTROLRESPONSE_STATUS_NORESOURCES,0);
        pf.notify_firmware();
        wait(cpu.sleeps==6);
        if(cpu.requests!=5 || notifications!=8 || bus.opened!==2'b11)
            `uvm_fatal("CONTROL","Empty wake or error altered the session")
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_CONTROL_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
