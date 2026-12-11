class pdma_unsupported_command_test extends pdma_base_test;
    `uvm_component_utils(pdma_unsupported_command_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=unavailable_command();
        job.expect_payload_unchanged=1;
        flow_.open(job);
        flow_.submit(); flow_.expect_error(EVENT_CODE_UNSUPPORTED);
        env.device.driver.reset_channel(flow_.channel); flow_.close(); cases++;
    endtask
endclass

class pdma_malformed_command_test extends pdma_base_test;
    `uvm_component_utils(pdma_malformed_command_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=settings(16);
        job.expect_payload_unchanged=1;
        flow_.open(job);
        job.opcode='1;
        flow_.submit(); flow_.expect_fatal(pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_COMMANDREAD);
        env.device.driver.reset_channel(flow_.channel); flow_.close(); cases++;
    endtask
endclass

class pdma_zero_length_copy_test extends pdma_base_test;
    `uvm_component_utils(pdma_zero_length_copy_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=settings(16);
        job.length=0;
        job.expect_payload_unchanged=1;
        flow_.open(job);
        flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

// Publish the successor after the failing descriptor response. With a peer
// occupying the engine, Fetch sees a changed producer before the error retires.
class pdma_fetch_failure_frontier_test extends pdma_base_test;
    `uvm_component_utils(pdma_fetch_failure_frontier_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
        expected_cases=platform.channel_count;
    endfunction
    virtual task run_scenario();
        foreach(env.device.channels[owner]) begin
            pdma_task_flow target=env.device.task_flow(owner), peer;
            pdma_read_witness failed=new;
            svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
            Command_t records[$];
            uvm_reg_data_t consumer;
            if(platform.channel_count>1) begin
                peer=env.device.task_flow((owner+1)%platform.channel_count);
                peer.open(single_burst_copy());
                platform.hold_write=1; peer.submit();
                wait(platform.held.size()!=0);
            end
            target.open(single_burst_copy()); target.job.expect_payload_unchanged=1;
            failed.address=target.channel.next_command_address();
            target.channel.read_reg(target.channel.registers.command_block.consumer_reg,consumer);
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,failed);
            inject(0,0,failed.address);
            records.push_back(target.job.command_record()); target.submit_records(records);
            wait(failed.observed);
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,failed);
            records.delete(); records.push_back(target.job.fence_record()); target.submit_records(records);
            if(peer!=null) begin
                platform.hold_write=0;
                foreach(platform.held[i]) platform.held[i].suspend_response=0;
                platform.held.delete();
                peer.expect_fence(); peer.close();
            end
            target.expect_fatal(pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_COMMANDREAD);
            target.channel.await_reg(target.channel.registers.command_block.consumer_reg,'1,consumer);
            platform.fault_enabled=0; env.device.driver.reset_channel(target.channel); target.close();
            target.open(single_burst_copy()); target.submit(); target.expect_fence(); target.close(); cases++;
        end
    endtask
endclass

class pdma_overflowing_copy_test extends pdma_base_test;
    `uvm_component_utils(pdma_overflowing_copy_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); expected_cases=4;
    endfunction
    virtual task run_scenario();
        for(int destination=0;destination<2;destination++)
            for(int start_wrap=0;start_wrap<2;start_wrap++) begin
                pdma_task_flow flow_=env.device.task_flow();
                pdma_task job=settings(16);
                CopyCommand_t record_value;
                LinearEndpoint_t endpoint='0;
                Command_t commands[$];
                job.expect_payload_unchanged=1;
                flow_.open(job);
                record_value=CopyCommand_t'(job.command_record());
                // MAX + MAX wraps the start, even when adding length carries
                // out of a 65-bit intermediate. MAX + 0 wraps only the end.
                LinearEndpoint_set_address(endpoint,'1);
                LinearEndpoint_set_offset(endpoint,start_wrap ? '1 : 0);
                if(destination) CopyCommand_set_destination(record_value,endpoint);
                else CopyCommand_set_source(record_value,endpoint);
                commands.push_back(Command_t'(record_value));
                commands.push_back(job.fence_record());
                flow_.submit_records(commands); flow_.expect_error(EVENT_CODE_INVALIDLENGTH);
                env.device.driver.reset_channel(flow_.channel); flow_.close(); cases++;
            end
    endtask
endclass

// A valid Trap opcode with Copy-only mode bits must fail at decode, before
// either its Trap side effect or the following Fence can become visible.
class pdma_reserved_trap_test extends pdma_base_test;
    `uvm_component_utils(pdma_reserved_trap_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=settings();
        CopyCommand_t invalid;
        Command_t records[$];
        ChannelIrqCause cause_reg=flow_.channel.registers.control_block.irq_block.cause_reg;
        uvm_reg_data_t cause;
        job.expect_payload_unchanged=1; flow_.open(job);
        invalid=CopyCommand_t'(job.trap_record());
        CopyCommand_set_options(invalid,COPYCOMMAND_OPTIONS_SOURCE_MODE_SCATTERGATHER<<COPYCOMMAND_OPTIONS_SOURCE_MODE_LSB);
        records.push_back(Command_t'(invalid)); records.push_back(job.fence_record());
        flow_.submit_records(records);
        flow_.expect_fatal(pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_COMMANDREAD);
        flow_.channel.read_reg(cause_reg,cause);
        if(cause[cause_reg.trap_field.get_lsb_pos()]!==0 || job.read_fence(env.memory)!==0)
            `uvm_fatal("TRAP_ENCODING","Malformed Trap or its successor produced a side effect")
        env.device.driver.reset_channel(flow_.channel); flow_.close(); cases++;
    endtask
endclass
