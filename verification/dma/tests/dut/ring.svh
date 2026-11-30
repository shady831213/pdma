class pdma_ring_wrap_test extends pdma_base_test;
    `uvm_component_utils(pdma_ring_wrap_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    virtual task run_scenario();
        longint unsigned ring_address=env.device.driver.channels[0].command_address;
        repeat(3) begin
            pdma_task_flow flow_=env.device.task_flow();
            pdma_task job=settings(32);
            flow_.open(job); flow_.submit(); flow_.expect_fence(); flow_.close();
            if(env.device.driver.channels[0].command_address!=ring_address)
                `uvm_fatal("RING_LIFETIME","Task close replaced channel ring")
        end
        if(env.device.driver.channels[0].producer!=6) `uvm_fatal("RING_WRAP","Distinct tasks did not retain producer cursor")
        cases++;
    endtask
endclass

// A completed Fence releases only its task's allocations. The following
// stopping error leaves its own Fence permanently unconsumed until reset.
class pdma_same_channel_lifetime_test extends pdma_base_test;
    `uvm_component_utils(pdma_same_channel_lifetime_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); expected_cases=2;
    endfunction
    virtual task run_scenario();
        pdma_task_flow first=env.device.task_flow(), second=env.device.task_flow();
        pdma_task rejected=settings(16);
        rejected.opcode=COMMANDHEADER_OPCODE_ATOMIC; rejected.expect_payload_unchanged=1;
        first.open(settings(32)); second.open(rejected);
        first.submit(); second.submit();
        second.expect_error(EVENT_CODE_UNSUPPORTED);
        first.expect_fence(); first.close(); cases++;
        second.channel.reset(); second.close(); cases++;
    endtask
endclass

// Exercise both split MMIO base writes and 64-bit AXI addresses on the wire.
// The inherited scenario fetches from the command ring, copies data, writes
// a Fence, then publishes a stopping error to the independently placed ring.
class pdma_high_ring_address_test extends pdma_same_channel_lifetime_test;
    `uvm_component_utils(pdma_high_ring_address_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        longint unsigned command_base,event_base;
        super.build_phase(phase);
        command_base={32'ha5a5_5a5a,platform.heap_base[31:0]};
        event_base={32'h5a5a_a5a5,platform.heap_base[31:0]};
        platform.command_ring_address=command_base;
        platform.event_ring_address[0]=event_base;
        platform.heap_size=command_base-platform.heap_base+platform.heap_size;
    endfunction
endclass

class pdma_ring_write_limits_test extends pdma_base_test;
    `uvm_component_utils(pdma_ring_write_limits_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); expected_cases=platform.channel_count;
    endfunction

    local task reject(pdma_channel ch,uvm_reg target,uvm_reg_data_t value,uvm_reg_data_t expected);
        uvm_status_e status;
        uvm_reg_data_t observed;
        target.write(status,value,UVM_FRONTDOOR);
        ch.read_reg(target,observed);
        if(status!==UVM_NOT_OK || observed!==expected)
            `uvm_fatal("RING_WRITE_LIMIT",$sformatf("%s write=%h status=%s expected readback=%h observed=%h",
                target.get_full_name(),value,status.name(),expected,observed))
    endtask

    local task check_channel(int index);
        pdma_task_flow flow_=env.device.task_flow(index);
        pdma_channel ch=flow_.channel;
        CommandRegisters cmd=ch.registers.command_block;
        EventRegisters evt=ch.registers.event_block;
        int unsigned capacity=platform.command_capacity;
        flow_.open(settings());
        ch.reset();
        // Publish a full ring before the first enable, so fetch cannot return credits.
        ch.write_reg(cmd.base_reg,ch.command_address);
        ch.write_reg(cmd.capacity_reg,capacity);
        for(int unsigned i=0;i<capacity;i++) ch.publish_record(flow_.job.trap_record(),i);
        ch.write_reg(cmd.producer_reg,capacity);
        reject(ch,cmd.capacity_reg,capacity/2,capacity);
        reject(ch,cmd.producer_reg,capacity+1,capacity);
        reject(ch,cmd.producer_reg,capacity-1,capacity);
        ch.write_reg(evt.capacity_reg,platform.event_capacity);
        reject(ch,evt.consumer_reg,1,0);

        // Reset discards the disabled queue. After enable, the original base
        // and capacity can be rewritten but a new binding must be rejected.
        ch.reset(); ch.configure();
        ch.write_reg(cmd.base_reg,ch.command_address);
        ch.write_reg(cmd.capacity_reg,capacity);
        reject(ch,cmd.base_reg,ch.command_address ^ (64'd1<<32),ch.command_address);
        reject(ch,cmd.capacity_reg,capacity*2,capacity);
        ch.write_reg(evt.base_reg,ch.event_address);
        ch.write_reg(evt.capacity_reg,platform.event_capacity);
        reject(ch,evt.base_reg,ch.event_address ^ (64'd1<<32),ch.event_address);
        reject(ch,evt.capacity_reg,platform.event_capacity*2,platform.event_capacity);
        flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
    virtual task run_scenario();
        foreach(env.device.channels[i]) check_channel(i);
    endtask
endclass
