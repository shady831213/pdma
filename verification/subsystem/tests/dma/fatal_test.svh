// A reserved RUSER on descriptor fetch raises a real sticky DMA fatal.
// Keep the response ring full on the first episode, then overflow the
// one-entry PF event ring and explicitly repair it before a third fault.
class fatal_test extends channel_session;
    `uvm_component_utils(fatal_test)
    local int unsigned episodes;
    local ControlEvent_t event_at_irq;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task verify_notification(bit overflow);
        word_t error;
        ControlEvent_t consumed;
        int wakes=cpu.sleeps;
        do @(posedge bus.clk); while(bus.event_irq!==1);
        episodes++;
        if(bus.fatal!==1 || bus.fatal_irq!==0 || bus.opened!=='0 || {bus.irq[0],bus.irq[1]}!=='0 ||
           cpu.fatal_deliveries!=episodes || pf.events_produced()!=1)
            `uvm_fatal("CONTAINMENT","Missing source or event published before containment")
        // Observe publication at the pulse. Software checks status before consuming.
        if(overflow && pf.peek_event()!==event_at_irq)
            `uvm_fatal("OVERFLOW","Unconsumed entry changed at overflow")
        event_at_irq=pf.peek_event();
        if(episodes==3) begin
            pf.consume_event(consumed);
            if(consumed!==event_at_irq) `uvm_fatal("EVENT","Entry changed after publication")
        end else begin
            pf.read_event_error(error);
            if(error!==(overflow ? NOTIFICATION_EVENT_ERROR_CODE_OVERFLOW : NOTIFICATION_EVENT_ERROR_CODE_NONE))
                `uvm_fatal("EVENT_ERROR","Unexpected PF delivery status")
        end
        if(ControlEvent_get_kind(event_at_irq)!==CONTROLEVENT_KIND_DMAFATAL ||
           ControlEvent_get_code(event_at_irq)!==pdma_rtl_DmaControlLayout::FATAL_CODE_INTERNAL)
            `uvm_fatal("EVENT","Missing or incorrect PF fatal event")
        wait(cpu.sleeps>wakes);
        if(bus.event_pulses!=episodes) `uvm_fatal("EVENT","Repeated fatal notification")
    endtask

    local task fault_and_recover(bit overflow);
        pdma_task_flow flow_=platform.pf.channels[0].task_flow(platform.completed);
        pdma_channel driver=flow_.channel;
        pdma_task job=new("rejected_fetch");
        ControlResponse_t held;
        word_t error;
        if(episodes==0) held=pf.peek();
        job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        job.expect_payload_unchanged=1;
        flow_.open(job);
        platform.cfg.fault_enabled[0]=1;
        platform.cfg.fault_address[0]=driver.next_command_address();
        platform.cfg.fault_reason[0]=2'b10;
        bus.work_active=1;
        bus.expect_dma_failure=1;
        flow_.submit();
        verify_notification(overflow);
        platform.cfg.fault_enabled=0;
        if(job.read_fence(platform.pf.memory)!==0) `uvm_fatal("FATAL","Successor Fence escaped")
        expect_work_denied(0);
        expect_work_denied(1);
        if(episodes==1) begin
            if(pf.peek()!==held) `uvm_fatal("RESPONSE","Event overwrote outstanding response")
            pf.consume();
        end
        command(CONTROLREQUEST_OPCODE_RESETCHANNEL,0,CONTROLRESPONSE_STATUS_DEVICEFAILED,2'b00);
        if(bus.event_pulses!=episodes || pf.events_produced()!=1)
            `uvm_fatal("EVENT","One fault reported more than once")
        // Work was already revoked. This test platform has no posted accesses:
        // every issued Work operation has returned, including the denied probes.
        command(CONTROLREQUEST_OPCODE_RESETDMA,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        if({bus.fatal,bus.fatal_irq}!==0) `uvm_fatal("RESET","DMA did not recover")
        bus.expect_dma_failure=0;
        bus.work_active=0;
        driver.configured=0;
        flow_.retire_after_reset();
        if(overflow) begin
            pf.read_event_error(error);
            if(error!==NOTIFICATION_EVENT_ERROR_CODE_OVERFLOW)
                `uvm_fatal("RECOVERY","ResetDma cleared event error")
            command(CONTROLREQUEST_OPCODE_RESETEVENTS,0,CONTROLRESPONSE_STATUS_INVALIDSTATE,2'b00);
            pf.repair_events();
            command(CONTROLREQUEST_OPCODE_RESETEVENTS,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
            pf.read_event_error(error);
            if(error!==0 || pf.events_produced()!=0)
                `uvm_fatal("RECOVERY","Stale event or retained error after ResetEvents")
        end
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,CONTROLRESPONSE_STATUS_NORESOURCES,2'b00);
        command(CONTROLREQUEST_OPCODE_RESETCHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b01);
        expect_clean(driver);
        check_copy(0);
    endtask

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b01);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,1);
        platform.pf.channels[0].driver.setup();
        fault_and_recover(0);
        fault_and_recover(1);
        fault_and_recover(0);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        if(bus.event_pulses!=episodes || cpu.fatal_deliveries!=episodes)
            `uvm_fatal("EVENT","Duplicate or lost fatal notification")
        platform.pf.channels[0].driver.release_rings();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_FATAL_RECOVERY_OK episodes=%0d requests=%0d",episodes,sent);
        $display("PDMA_FATAL_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
