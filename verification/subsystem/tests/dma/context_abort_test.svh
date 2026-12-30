// A parked Wait and its queued Fence both name the disposable context.
// The command ring survives, and its next independent Copy must complete.
class context_abort_test extends control_session;
    `uvm_component_utils(context_abort_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    task main_phase(uvm_phase phase);
        pdma_task_flow flow_=platform.pf.channels[0].task_flow(platform.completed);
        pdma_wait_task job=new("blocked_wait");
        pdma_channel driver=flow_.channel;
        uvm_reg_data_t consumer;
        phase.raise_objection(this);
        if(`PDMA_CONTEXTS<2) `uvm_fatal("PROFILE","At least two contexts required")
        start_session();
        manage(CREATE,PF,0);
        manage(CREATE,PF,1);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,OK,2'b01);
        driver.setup();
        job.target_value=1;
        job.source_context=1;
        job.fence_context=1;
        flow_.open(job);
        bus.work_active=1;
        flow_.submit();
        // Observe a real dependency read before asking PF to abort.
        do @(posedge bus.bus_clk); while(!(bus.memory.arvalid && bus.memory.arready &&
            bus.memory.araddr==job.source_address && bus.memory.aruser[31:0]==1));
        driver.sync_work_writes();
        manage(ABORT_OP,PF,0,CONTROLRESPONSE_STATUS_CONTEXTBUSY);
        manage(ABORT_OP,PF,1);
        driver.read_reg(driver.registers.command_block.consumer_reg,consumer);
        if(consumer!==driver.producer || job.read_fence(flow_.memory)!==0 || driver.delivered)
            `uvm_fatal("ABORT","Abort left old work or delivered a completion")
        flow_.confirm_discard();
        flow_.close();
        bus.work_active=0;
        manage(DESTROY,PF,1);
        manage(CREATE,VF,1);
        check_copy(0);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,0,OK,2'b00);
        driver.release_rings();
        manage(DESTROY,PF,0);
        manage(DESTROY,VF,1);
        finish_session();
        $display("PDMA_CONTEXT_ABORT_OK requests=%0d",sent);
        $display("PDMA_CONTEXT_ABORT_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
