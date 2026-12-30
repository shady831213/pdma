// One active PF client. Management completion is independent of data IRQs.
virtual class channel_session extends firmware_test;
    protected pf_control pf;
    protected int unsigned sent;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    task start_session();
        pf=new(bus,platform.pf.memory,platform.pf.allocator);
        boot_hart();
        pf.publish();
    endtask

    task command(int unsigned opcode, int unsigned channel, int unsigned status,
                 logic [CHANNELS-1:0] windows, bit retain_response=0, int unsigned target=0);
        ControlResponse_t response;
        longint unsigned id=64'hff00_1234_0000_0000+sent;
        int unsigned wakes=cpu.sleeps;
        sent++;
        pf.submit(id,target,opcode,channel);
        pf.notify_firmware();
        repeat(2) do @(posedge bus.clk); while(bus.response_irq!==1);
        response=pf.peek();
        if(ControlResponse_get_id(response)!==id || ControlResponse_get_status(response)!==status ||
           ControlResponse_get_channel(response)!==channel || pf.consumed()!=sent ||
           bus.opened!==windows)
            `uvm_fatal("SESSION","Incorrect response or ownership")
        if(opcode==CONTROLREQUEST_OPCODE_ACQUIRECHANNEL && status==CONTROLRESPONSE_STATUS_SUCCESS) begin
            if(channel>=CHANNELS || bus.owner[channel]!==target)
                `uvm_fatal("SESSION","Firmware granted a channel to the wrong Function")
            bus.expected_function[channel]=target;
        end
        if(!retain_response) pf.consume();
        wait(cpu.sleeps>wakes);
    endtask

    task expect_clean(pdma_channel driver);
        uvm_reg_data_t value;
        driver.read_reg(driver.registers.control_block.config_block.enable_reg,value);
        if(value!==0) `uvm_fatal("RESET","Old enable survived reset")
        driver.read_reg(driver.registers.command_block.base_reg,value);
        if(value!==0) `uvm_fatal("RESET","Old command ring survived reset")
    endtask

    task check_copy(int ch);
        pdma_task job=new("check_copy");
        pdma_task_flow flow_=platform.pf.channels[ch].task_flow(platform.completed);
        job.length=137;
        job.trap_after_fence=1;
        flow_.open(job);
        bus.work_active=1;
        flow_.submit();
        flow_.expect_interrupt(TASK_SUCCESS);
        flow_.channel.sync_work_writes();
        flow_.close();
        bus.work_active=0;
    endtask
endclass
