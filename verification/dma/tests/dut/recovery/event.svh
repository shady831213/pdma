class pdma_event_boundary_test extends pdma_base_test;
    `uvm_component_utils(pdma_event_boundary_test)
    protected svt_axi_vif bus;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        longint unsigned page;
        super.build_phase(phase);
        if(!uvm_config_db#(svt_axi_vif)::get(this,"env.memory_bus","vif",bus))
            `uvm_fatal("EVENT_STIMULUS","Missing memory bus")
        expected_cases=platform.channel_count;
        page=platform.heap_base/pdma_configuration::AXI_BOUNDARY_BYTES+1;
        for(int owner=0;owner<platform.channel_count;owner++)
            platform.event_ring_address[owner]=(page+owner)*pdma_configuration::AXI_BOUNDARY_BYTES-EVENT_ALIGNMENT;
    endfunction
    virtual task run_scenario();
        foreach(env.device.channels[i]) check_boundary(i);
    endtask
    // Pause B at each real event fragment. AW supplies the extent even when W
    // arrived first. The caller decides when the final B may return.
    protected task hold_publication(pdma_task_flow flow_);
        longint unsigned base=flow_.channel.event_address, address;
        int unsigned bytes;
        platform.hold_write=1;
        fork
            flow_.submit();
            begin
                do begin
                    @(posedge bus.common_aclk iff (bus.slave_if[0].awvalid && bus.slave_if[0].awready));
                    address=bus.slave_if[0].awaddr;
                    bytes=(int'(bus.slave_if[0].awlen)+1) << bus.slave_if[0].awsize;
                    if(address<base || address+bytes>base+EVENT_SIZE)
                        `uvm_fatal("EVENT_STIMULUS","Unexpected write while waiting for the event")
                    wait(platform.held.size()!=0);
                    check_unpublished(flow_);
                    if(address+bytes<base+EVENT_SIZE) release_write();
                end while(address+bytes<base+EVENT_SIZE);
            end
        join
        platform.hold_write=0;
    endtask
    protected function void release_write();
        svt_axi_transaction item=platform.held.pop_front();
        item.suspend_response=0;
    endfunction
    protected task check_unpublished(pdma_task_flow flow_);
        pdma_channel ch=flow_.channel;
        ChannelIrqCause cause_reg=ch.registers.control_block.irq_block.cause_reg;
        uvm_reg_data_t producer,cause;
        ch.read_reg(ch.registers.event_block.producer_reg,producer);
        ch.read_reg(cause_reg,cause);
        if(producer!==0 || cause[cause_reg.event_non_empty_field.get_lsb_pos()]!==0 ||
            cause[cause_reg.channel_fatal_field.get_lsb_pos()]!==0 || flow_.job.read_fence(env.memory)!==0)
            `uvm_fatal("EVENT_PUBLICATION","Unexpected event publication, channel fatal or successor Fence")
    endtask
    local task check_boundary(int owner);
        pdma_task_flow flow_=env.device.task_flow(owner);
        pdma_task job=unavailable_command();
        pdma_channel channel=flow_.channel;
        longint unsigned address=channel.event_address;
        int unsigned consumer_before=channel.event_consumer;
        if(address%pdma_configuration::AXI_BOUNDARY_BYTES+EVENT_SIZE<=pdma_configuration::AXI_BOUNDARY_BYTES)
            `uvm_fatal("EVENT_BOUNDARY","Event entry must straddle an AXI page boundary")
        job.expect_payload_unchanged=1;
        for(int i=0;i<platform.event_capacity*EVENT_SIZE;i++) env.memory.write_byte(address+i,8'ha5);
        flow_.open(job); hold_publication(flow_); release_write();
        flow_.expect_error(EVENT_CODE_UNSUPPORTED);
        if(channel.event_consumer!=consumer_before+1)
            `uvm_fatal("EVENT_BOUNDARY","Error event was not consumed exactly once")
        for(int i=EVENT_SIZE;i<platform.event_capacity*EVENT_SIZE;i++)
            if(env.memory.read_byte(address+i)!==8'ha5)
                `uvm_fatal("EVENT_BOUNDARY","Error publication overwrote an adjacent event slot")
        env.device.driver.reset_channel(channel); flow_.close(); cases++;
    endtask
endclass

// The first page already contains the task ID when the final event B fails.
class pdma_event_tail_error_test extends pdma_event_boundary_test;
    `uvm_component_utils(pdma_event_tail_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        foreach(env.device.channels[i]) begin
            pdma_task_flow flow_=env.device.task_flow(i);
            pdma_channel ch=flow_.channel;
            longint unsigned base=ch.event_address;
            int injections_before=platform.injected;
            pdma_result result=new;
            bit available;
            uvm_reg_data_t cause;
            flow_.open(unavailable_command());
            for(int b=0;b<EVENT_SIZE;b++) env.memory.write_byte(base+b,8'ha5);
            inject(1,0,base+EVENT_SIZE-1,1);
            hold_publication(flow_);
            if(platform.injected!=injections_before+1 ||
                env.memory.read_long(base+EVENT_ID_OFFSET)!==flow_.job.id)
                `uvm_fatal("EVENT_TAIL_STIMULUS","Expected a committed task ID and an injected final write error")
            release_write();
            flow_.expect_fatal(pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_EVENTWRITE);
            ch.pop_event(result,available);
            ch.read_reg(ch.registers.control_block.irq_block.cause_reg,cause);
            if(available || cause[ch.registers.control_block.irq_block.cause_reg.event_non_empty_field.get_lsb_pos()]!==0 ||
                env.control.fatal!==0)
                `uvm_fatal("EVENT_TAIL_ERROR","A partial event became consumable or the failure escaped its channel")
            platform.fault_enabled=0;
            env.device.driver.reset_channel(ch); flow_.close();
            flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close();
            cases++;
        end
    endtask
endclass

class pdma_event_channel_reset_test extends pdma_event_boundary_test;
    `uvm_component_utils(pdma_event_channel_reset_test)
    typedef enum {ChannelReset, DmaReset, FatalThenReset, FatalThenReturn} event_recovery;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        foreach(env.device.channels[i]) reset_with_event(i,ChannelReset);
    endtask
    protected task reset_with_event(int owner,event_recovery action);
        pdma_task_flow flow_=env.device.task_flow(owner), peer;
        pdma_channel ch=flow_.channel;
        pdma_device dev=env.device.driver;
        bit global_scope=action!=ChannelReset;
        Reset reset_reg=global_scope ? dev.registers.reset_reg : env.device.driver.channel_reset_reg(ch);
        uvm_reg_data_t busy;
        flow_.open(unavailable_command()); hold_publication(flow_);
        if(action inside {FatalThenReset,FatalThenReturn}) begin
            peer=env.device.task_flow((owner+1)%platform.channel_count);
            peer.open(settings());
            inject(0,2'b10,peer.channel.next_command_address());
            peer.submit();
            dev.await_reg(dev.registers.fatal_reg,'1,pdma_rtl_DmaControlLayout::FATAL_CODE_INTERNAL);
            if(!platform.injected || peer.job.read_fence(env.memory)!==0)
                `uvm_fatal("EVENT_PEER_FATAL","Missing peer fetch failure or unexpected peer completion")
            platform.fault_enabled=0;
            check_unpublished(flow_);
        end
        if(action==FatalThenReturn) begin
            fork
                release_write();
                @(posedge bus.common_aclk iff (bus.slave_if[0].bvalid && bus.slave_if[0].bready));
            join
            check_unpublished(flow_);
        end
        if(global_scope) dev.request_reset(); else env.device.driver.request_channel_reset(ch);
        if(action!=FatalThenReturn) begin
            env.device.driver.read_reg(reset_reg,busy);
            if(busy!==1) `uvm_fatal("EVENT_RESET_DRAIN","Reset completed with the event B response still held")
            check_unpublished(flow_);
            release_write();
        end
        ch.await_reg(reset_reg,'1,0);
        check_unpublished(flow_);
        env.device.cancel(flow_, global_scope);
        if(peer!=null) env.device.cancel(peer, 1);
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close();
        cases++;
    endtask
endclass

class pdma_event_global_reset_test extends pdma_event_channel_reset_test;
    `uvm_component_utils(pdma_event_global_reset_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        expected_cases=platform.channel_count>1 ? 3 : 1;
        platform.memory_outstanding=4;
    endfunction
    virtual task run_scenario();
        reset_with_event(0,DmaReset);
        if(platform.channel_count>1) begin
            reset_with_event(platform.channel_count-1,FatalThenReset);
            reset_with_event(platform.channel_count-1,FatalThenReturn);
        end
    endtask
endclass
