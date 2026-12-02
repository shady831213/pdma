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
        flow_.channel.reset(); flow_.close(); cases++;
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
        flow_.channel.reset(); flow_.close(); cases++;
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
                flow_.channel.reset(); flow_.close(); cases++;
            end
    endtask
endclass
