// The held Copy belongs to channel 1. Channel 0 can still fetch its
// descriptor independently of the stalled write on the shared engine.
virtual class fatal_session extends drain_session;
    local pdma_task_flow fault;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    protected task prepare_peer_fault();
        pdma_task job=new("fault_during_peer_write");
        fault=platform.pf.channels[0].task_flow(platform.completed);
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b01);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b11);
        hold_copy(1);
        fault.channel.setup();
        job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        fault.open(job);
    endtask

    protected task inject_and_observe_fatal();
        ControlEvent_t entry;
        platform.cfg.fault_enabled[0]=1;
        platform.cfg.fault_address[0]=fault.channel.next_command_address();
        platform.cfg.fault_reason[0]=2'b10;
        bus.expect_dma_failure=1;
        fault.submit();
        wait(bus.event_pulses!=0);
        pf.consume_event(entry);
        if(bus.opened!=='0 || bus.fatal!==1 || bus.fatal_irq!==0 ||
           ControlEvent_get_kind(entry)!==CONTROLEVENT_KIND_DMAFATAL ||
           ControlEvent_get_code(entry)!==pdma_rtl_DmaControlLayout::FATAL_CODE_INTERNAL)
            `uvm_fatal("CONTAIN","PF was not notified while the peer write was outstanding")
        platform.cfg.fault_enabled=0;
    endtask

    protected task verify_recovery();
        if(drained!=1 || resetting || bus.fatal!==0 || bus.event_pulses!=1 ||
           cpu.fatal_deliveries!=1 || fault.job.read_fence(platform.pf.memory)!==0)
            `uvm_fatal("DRAIN","Incorrect global reset completion")
        bus.expect_dma_failure=0;
        retire_held_copy();
        fault.channel.configured=0;
        fault.retire_after_reset();
        command(CONTROLREQUEST_OPCODE_RESETCHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b10);
        expect_clean(platform.pf.channels[1].driver);
        check_copy(1);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b10);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        foreach(platform.pf.channels[ch]) platform.pf.channels[ch].driver.release_rings();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
    endtask
endclass
