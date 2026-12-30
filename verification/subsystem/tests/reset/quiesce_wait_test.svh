// Start with an unsatisfied memory dependency and no running firmware.
// The first real boot following physical reset must start a fresh session.
class quiesce_wait_test extends control_session;
    `uvm_component_utils(quiesce_wait_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    task main_phase(uvm_phase phase);
        pdma_task_flow flow_=platform.pf.channels[0].task_flow(platform.completed);
        pdma_channel driver=flow_.channel;
        pdma_wait_task job=new("abandoned_wait");
        word_t data;
        phase.raise_objection(this);
        bus.transfer(bus.firmware,1,window(0)+CONTROL_OPEN_OFFSET,1,data);
        driver.setup();
        job.target_value=1;
        flow_.open(job);
        bus.work_active=1;
        flow_.submit();
        do @(posedge bus.bus_clk); while(!(bus.memory.arvalid && bus.memory.arready &&
                                       bus.memory.araddr==job.source_address));
        @(negedge bus.core_clk);
        bus.quiesce_req=1;
        await_quiescence();
        if(job.read_fence(flow_.memory)!==0) `uvm_fatal("QUIESCE","Passed an unsatisfied Wait")
        power_on();
        driver.configured=0;
        flow_.retire_after_reset();
        bus.work_active=0;
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,OK,2'b01);
        expect_clean(driver);
        check_copy(0);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,0,OK,2'b00);
        driver.release_rings();
        finish_session();
        $display("PDMA_QUIESCE_WAIT_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
