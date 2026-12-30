// One active PF client. Management completion is independent of data IRQs.
virtual class control_session extends firmware_test;
    protected pf_control pf;
    protected int unsigned sent;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    localparam int PF=0,VF=1;
    localparam int OK=CONTROLRESPONSE_STATUS_SUCCESS;
    localparam int CREATE=CONTROLREQUEST_OPCODE_CREATECONTEXT;
    localparam int DESTROY=CONTROLREQUEST_OPCODE_DESTROYCONTEXT;
    localparam int ABORT_OP=CONTROLREQUEST_OPCODE_ABORTCONTEXT;
    localparam int DRAIN=CONTROLREQUEST_OPCODE_DRAINCONTEXT;
    localparam int DEFAULT_SPACE=CONTEXTATTRIBUTES_ADDRESS_SPACE_DEFAULT;
    localparam int PASID=CONTEXTATTRIBUTES_ADDRESS_SPACE_PASID;

    // Observe the firmware's completed status reads, never an internal busy bit.
    protected int unsigned pending_reads;
    virtual function void write(hart_access item);
        super.write(item);
        if(!item.writing &&
           item.address==MANAGEMENT+CONTEXT_TABLE+pdma_subsystem_ContextManagementRegistersLayout::RESULT_OFFSET &&
           item.data==pdma_subsystem_ContextManagementRegistersLayout::RESULT_STATE_PENDING)
            pending_reads++;
    endfunction

    task start_session();
        pf=new(bus,platform.pf.memory,platform.pf.allocator);
        boot_hart();
        pf.publish();
    endtask

    task finish_session();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
    endtask

    // Every synchronous PF operation observes both notifications, first
    // consumption then publication, and validates its own response slot.
    local task exchange(input int unsigned opcode,target,channel,selector,
                        input ContextAttributes_t attrs, input int unsigned expected,
                        output ControlResponse_t response);
        longint unsigned id=64'hff00_1234_0000_0000+sent;
        sent++;
        pf.submit(id,target,opcode,channel,selector,attrs);
        pf.notify_firmware();
        repeat(2) do @(posedge bus.clk); while(bus.response_irq!==1);
        response=pf.peek();
        if(ControlResponse_get_id(response)!==id || ControlResponse_get_status(response)!==expected ||
           pf.consumed()!=sent)
            `uvm_fatal("SESSION",$sformatf("Request %0d op=%0d expected status=%0d received %h",
                sent,opcode,expected,response))
    endtask

    task command(int unsigned opcode, int unsigned channel, int unsigned status,
                 logic [CHANNELS-1:0] windows, bit retain_response=0, int unsigned target=0);
        ControlResponse_t response;
        int unsigned wakes=cpu.sleeps;
        exchange(opcode,target,channel,0,'0,status,response);
        if(ControlResponse_get_channel(response)!==channel || bus.opened!==windows)
            `uvm_fatal("SESSION","Incorrect response or ownership")
        if(opcode==CONTROLREQUEST_OPCODE_ACQUIRECHANNEL && status==CONTROLRESPONSE_STATUS_SUCCESS) begin
            if(channel>=CHANNELS || bus.owner[channel]!==target)
                `uvm_fatal("SESSION","Firmware granted a channel to the wrong Function")
            bus.expected_function[channel]=target;
        end
        if(!retain_response) pf.consume();
        wait(cpu.sleeps>wakes);
    endtask

    // Only successful allocation and destruction change the independent
    // expected table. Check the entire response, including the failed channel.
    protected task manage(int opcode,target,selector,expected=OK,mode=DEFAULT_SPACE,pasid=0,failed_ch=-1);
        ControlResponse_t response;
        ContextAttributes_t attrs='0;
        int unsigned wakes=cpu.sleeps;
        int unsigned requested=opcode==CREATE ? '1 : selector;
        int unsigned result=expected==OK ? selector : requested;
        int unsigned channel=failed_ch;
        ContextAttributes_set_address_space(attrs,mode);
        ContextAttributes_set_pasid(attrs,pasid);
        exchange(opcode,target,'1,requested,attrs,expected,response);
        if(ControlResponse_get_context(response)!==result || ControlResponse_get_channel(response)!==channel)
            `uvm_fatal("CONTEXT",$sformatf("Request %0d op=%0d expected status=%0d selector=%0d received %h",
                sent,opcode,expected,result,response))
        if(expected==OK && opcode==CREATE) bus.bindings[selector]='{target,mode==PASID,pasid[19:0]};
        if(expected==OK && opcode==DESTROY) bus.bindings.delete(selector);
        pf.consume();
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
