// Borrow the populated response slot until the Fence is visible. No host
// writes may seed the source. Retain the normal task checker and red zones.
class response_copy extends pdma_task;
    ControlResponse_t response;
    function new(longint unsigned source,ControlResponse_t value);
        super.new("response_copy");
        source_address=source; source_base=source;
        length=CONTROLRESPONSE_SIZE;
        response=value;
        trap_after_fence=1;
    endfunction
    virtual task allocate(jvs_memory_allocator allocator,pdma_memory memory);
        allocate_destination(allocator,memory);
        memory.permit(source_address,source_address,length,source_context,0,channel_id);
        foreach(expected[i]) begin
            expected[i]=response[8*i+:8];
            memory.write_byte(dest_address+i,~expected[i]);
        end
    endtask
    virtual task deallocate(jvs_memory_allocator allocator,pdma_memory memory);
        memory.release_regions(source_address);
        super.deallocate(allocator,memory);
    endtask
endclass

class dma_test extends firmware_test;
    `uvm_component_utils(dma_test)
    localparam longint unsigned TAG=64'hf701_2345_6789_abcd;
    local pf_control pf;

    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task acquire(int index);
        ControlResponse_t entry;
        pf.notify_firmware();
        // Deliberately service the PF after both doorbells have passed.
        wait(cpu.sleeps==index+2);
        pf.wait_response();
        entry=pf.peek();
        if(ControlResponse_get_id(entry)!==TAG+index ||
           ControlResponse_get_context(entry)!==~(TAG[31:0]+index) ||
           ControlResponse_get_status(entry)!==CONTROLRESPONSE_STATUS_SUCCESS ||
           ControlResponse_get_channel(entry)!==index || pf.consumed()!=index+1 ||
           bus.owner[index]!==0 || bus.opened[index]!==1)
            `uvm_fatal("ACQUIRE","Incorrect PF grant or stale control record")
    endtask

    // Copy the next request into the free slot, then copy the firmware's
    // response out. One Fence and Trap order both copies before publication.
    local task exchange();
        pdma_channel_env channel=platform.pf.channels[0];
        pdma_channel driver=channel.driver;
        pdma_task_flow flow_=channel.task_flow(platform.completed);
        pdma_task put=new("request_copy");
        response_copy get_response=new(pf.current_response(),pf.peek());
        ControlRequest_t entry=pf.request(TAG+1);
        jvs_memory_acc_block staging;
        Command_t batch[$];
        uvm_reg_data_t cause;
        int unsigned reads=platform.store.reads, writes=platform.store.writes;
        driver.setup();
        platform.pf.allocator.malloc(staging,CONTROLREQUEST_SIZE,ALIGN_DWORD);
        if(staging==null) `uvm_fatal("PF_HEAP","Cannot allocate request staging buffer")
        put.id=driver.next_id++;
        put.length=CONTROLREQUEST_SIZE;
        put.source_address=staging.get_s_addr();
        put.source_base=put.source_address;
        put.dest_address=pf.next_request();
        for(int i=0;i<put.length;i++) begin
            platform.pf.memory.write_byte(put.source_base+i,entry[i*8+:8]);
            platform.pf.memory.write_byte(put.dest_address+i,~entry[i*8+:8]);
        end
        platform.pf.memory.permit(put.source_base,put.source_base,put.length,0,0);
        platform.pf.memory.permit(put.dest_address,put.dest_address,put.length,0,1);
        flow_.open(get_response);
        batch.push_back(put.command_record());
        batch.push_back(get_response.command_record());
        batch.push_back(get_response.fence_record());
        batch.push_back(get_response.trap_record());
        bus.work_active=1;
        flow_.submit_records(batch);
        flow_.expect_interrupt(TASK_SUCCESS);
        driver.sync_work_writes();
        driver.read_reg(driver.registers.control_block.irq_block.cause_reg,cause);
        if(cause!==0 || {bus.irq[0],bus.irq[1]}!=='0 || driver.delivered!=1 ||
           platform.store.reads<=reads || platform.store.writes<=writes)
            `uvm_fatal("DMA","Missing AXI backing access or incorrect IRQ service")
        for(int i=0;i<put.length;i++)
            if(platform.pf.memory.read_byte(put.dest_address+i)!==entry[i*8+:8])
                `uvm_fatal("REQUEST","DMA did not populate the request slot")
        $display("PDMA_SHARED_COPY_OK bytes=%0d fence=%h irq=%0d",put.length+get_response.length,
            get_response.read_fence(platform.pf.memory),driver.delivered);
        flow_.close();
        platform.pf.memory.release_regions(put.source_base);
        platform.pf.memory.release_regions(put.dest_address);
        platform.pf.allocator.free(staging);
        bus.work_active=0;
    endtask

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        pf=new(bus,platform.pf.memory,platform.pf.allocator);
        boot_hart();
        expect_work_denied(0);
        pf.publish();
        pf.submit(TAG);
        acquire(0);
        expect_work_denied(1);
        exchange();
        pf.consume();
        pf.publish_request();
        acquire(1);
        pf.consume();
        if(cpu.requests!=2 || bus.delivered!=2 || bus.opened!==2'b11)
            `uvm_fatal("DMA","Second request did not complete cleanly")
        cpu.finish_at_wfi();
        power_on();
        platform.pf.channels[0].driver.release_rings();
        pf.release_buffers();
        $display("PDMA_DMA_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
