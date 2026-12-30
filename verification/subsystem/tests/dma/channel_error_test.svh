// A bad payload is reported in the owner's DMA event ring. Failure to fetch
// the command itself has no task ID and must use the channel fatal register.
class channel_error_test extends channel_session;
    `uvm_component_utils(channel_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local int unsigned errors;
    local task fail_and_recover(bit fetch);
        pdma_task_flow failed=platform.pf.channels[0].task_flow(platform.completed);
        pdma_channel driver=failed.channel;
        pdma_task job=new("failed_copy");
        int before_irq=driver.delivered;
        int before_request=cpu.requests;
        job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        job.expect_payload_unchanged=1;
        failed.open(job);
        platform.cfg.fault_enabled[0]=1;
        platform.cfg.fault_reason[0]=0;
        platform.cfg.fault_address[0]=fetch ? driver.next_command_address() : job.source_address;
        bus.work_active=1;
        failed.submit();
        if(fetch) failed.expect_interrupt(TASK_FATAL,pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_COMMANDREAD);
        else failed.expect_interrupt(TASK_ERROR,EVENT_CODE_READERROR);
        platform.cfg.fault_enabled=0;
        driver.sync_work_writes();
        if(driver.delivered!=before_irq+1 || cpu.requests!=before_request ||
           cpu.fatal_deliveries!=0 || pf.events_produced()!=0 || bus.opened!==2'b11)
            `uvm_fatal("SCOPE","Local error escaped its channel")
        // Peer must progress before PF asks firmware to reset the stopped owner.
        check_copy(1);
        command(CONTROLREQUEST_OPCODE_RESETCHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b11);
        expect_clean(driver);
        driver.configured=0;
        failed.close();
        errors++;
        check_copy(0);
    endtask

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b01);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b11);
        foreach(platform.pf.channels[ch]) platform.pf.channels[ch].driver.setup();
        fail_and_recover(0);
        fail_and_recover(1);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b10);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        foreach(platform.pf.channels[ch]) platform.pf.channels[ch].driver.release_rings();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_CHANNEL_ERROR_OK errors=%0d requests=%0d",errors,sent);
        $display("PDMA_CHANNEL_ERROR_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
