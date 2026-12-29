// PF software uses the control ring. The independent hart observer checks
// the order of completed MMIO accesses, including the selected reset bank.
class lifecycle_test extends firmware_test;
    `uvm_component_utils(lifecycle_test)
    localparam int CH=1;
    local pf_control pf;
    local int unsigned sent, drained, busy_reads;
    local bit resetting;

    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction

    virtual function void write(hart_access item);
        word_t reset_base=ADMIN+pdma_rtl_DmaRegistersLayout::admin_offset(CHANNELS)
                        +pdma_rtl_DmaAdminLayout::channels_offset(CHANNELS);
        word_t reset_addr=reset_base+CH*pdma_rtl_DmaAdminLayout::channels_stride(CHANNELS)
                        +pdma_rtl_ChannelAdminLayout::RESET_OFFSET;
        super.write(item);
        if(item.address!=reset_addr) return;
        if(bus.opened!==2'b01 || pf.produced()!=sent-1)
            `uvm_fatal("RESET","Window reopened or success published before DMA drained")
        if(item.writing) begin
            if(resetting || item.data!==1) `uvm_fatal("RESET","Invalid reset request")
            resetting=1;
        end else begin
            if(!resetting) `uvm_fatal("RESET","Reset status read without a request")
            if(item.data===0) begin
                resetting=0;
                drained++;
            end else if(item.data===1) busy_reads++;
            else `uvm_fatal("RESET","Unexpected Admin status")
        end
    endfunction

    local task transact(int unsigned opcode, int unsigned channel, int unsigned status,
                        logic[1:0] windows, int unsigned completed);
        ControlResponse_t response;
        longint unsigned id=64'hff00_1234_0000_0000+sent;
        int unsigned wakes=cpu.sleeps;
        sent++;
        pf.submit(id,0,opcode,channel);
        pf.notify_firmware();
        repeat(2) do @(posedge bus.clk); while(bus.response_irq!==1);
        response=pf.peek();
        if(ControlResponse_get_id(response)!==id || ControlResponse_get_status(response)!==status ||
           ControlResponse_get_channel(response)!==channel || pf.consumed()!=sent ||
           bus.opened!==windows || drained!=completed || resetting)
            `uvm_fatal("LIFECYCLE",$sformatf("Incorrect response or ownership for request %0d",sent))
        pf.consume();
        wait(cpu.sleeps>wakes);
    endtask

    local task expect_clean(pdma_channel driver);
        uvm_reg_data_t value;
        driver.read_reg(driver.registers.control_block.config_block.enable_reg,value);
        if(value!==0) `uvm_fatal("RESET","Old enable survived reset")
        driver.read_reg(driver.registers.command_block.base_reg,value);
        if(value!==0) `uvm_fatal("RESET","Old command ring survived reset")
    endtask

    // Hold the Copy write response across the posted-write readback. Work
    // can synchronize now, but firmware must not report reset completion.
    local task reset_during_copy(pdma_channel driver);
        pdma_task job=new("outstanding_copy");
        pdma_task_flow flow_=platform.channels[CH].task_flow(platform.completed);
        job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        driver.setup();
        flow_.open(job);
        bus.work_active=1;
        platform.cfg.hold_write=1;
        flow_.submit();
        wait(platform.cfg.held.size()>0);
        driver.sync_work_writes();
        fork
            transact(CONTROLREQUEST_OPCODE_RESETCHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,1);
            begin
                wait(busy_reads>0);
                if(!resetting || pf.produced()!=sent-1 || job.read_fence(platform.memory)!==0)
                    `uvm_fatal("DRAIN","Reset or successor Fence completed before AXI write response")
                platform.cfg.hold_write=0;
                foreach(platform.cfg.held[i]) platform.cfg.held[i].suspend_response=0;
                platform.cfg.held.delete();
            end
        join
        expect_clean(driver);
        if(job.read_fence(platform.memory)!==0)
            `uvm_fatal("DRAIN","Old Fence escaped reset")
        driver.configured=0;
        flow_.retire_after_reset();
        bus.work_active=0;
        $display("PDMA_DRAIN_OK channel=%0d busy_reads=%0d",CH,busy_reads);
    endtask

    local task copy_after_regrant(pdma_channel driver);
        pdma_task job=new("regrant_copy");
        pdma_task_flow flow_=platform.channels[CH].task_flow(platform.completed);
        job.length=137;
        job.trap_after_fence=1;
        driver.setup();
        flow_.open(job);
        bus.work_active=1;
        flow_.submit();
        flow_.expect_interrupt(TASK_SUCCESS);
        driver.sync_work_writes();
        flow_.close();
        bus.work_active=0;
    endtask

    task main_phase(uvm_phase phase);
        pdma_channel driver=platform.channels[CH].driver;
        pdma_channel peer=platform.channels[0].driver;
        uvm_reg_data_t value;
        phase.raise_objection(this);
        pf=new(bus,platform.memory,platform.allocator);
        boot_hart();
        pf.publish();
        transact(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,0);
        transact(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,0);
        peer.write_reg(peer.registers.control_block.irq_block.mask_reg,1);
        reset_during_copy(driver);
        driver.configure();
        driver.sync_work_writes();
        transact(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,2);
        expect_work_denied(CH);
        driver.release_rings();
        transact(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_NOTALLOCATED,2'b01,2);
        transact(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,2);
        expect_clean(driver);
        copy_after_regrant(driver);
        transact(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,3);
        driver.release_rings();
        peer.read_reg(peer.registers.control_block.irq_block.mask_reg,value);
        if(value!==1) `uvm_fatal("PEER","Unrelated channel state changed")
        expect_work_denied(CH);
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_REGRANT_OK channel=%0d drains=%0d requests=%0d",CH,drained,sent);
        $display("PDMA_LIFECYCLE_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
