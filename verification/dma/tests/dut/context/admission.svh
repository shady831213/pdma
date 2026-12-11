virtual class pdma_admission_race_test extends pdma_base_test;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.delay_max=0; platform.memory_default_ready=1; platform.memory_outstanding=8;
        clocks.select_mode("target"); clocks.jitter='{default:0}; clocks.period_ns[1]=16*clocks.period_ns[2];
    endfunction
    protected function pdma_read_witness command_tail(pdma_channel channel_);
        pdma_read_witness witness=new;
        witness.address=channel_.next_command_address()+COMMAND_SIZE-1;
        witness.match_byte=1;
        return witness;
    endfunction
endclass

// Move Drain capture across the last descriptor beat and registered grant.
// At every offset the published Copy belongs to the hardware's snapshot.
class pdma_drain_admission_race_test extends pdma_admission_race_test;
    `uvm_component_utils(pdma_drain_admission_race_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        expected_cases=16;
        for(int delay=0;delay<expected_cases;delay++) begin
            pdma_task job=single_burst_copy();
            pdma_read_witness descriptor_tail;
            job.source_context=~platform.ring_context; job.fence_context=platform.ring_context;
            flow_.open(job);
            descriptor_tail=command_tail(flow_.channel);
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,descriptor_tail);
            fork
                flow_.submit();
                begin
                    wait(descriptor_tail.observed);
                    repeat(delay) @(posedge env.control.core_clk);
                    env.control.request_maintenance(0,job.source_context,1<<flow_.channel.channel_id);
                    env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_Success,0,platform.poll_limit);
                    foreach(job.expected[i]) if(env.memory.read_byte(job.destination_byte(i))!==job.expected[i])
                        `uvm_fatal("DRAIN_ADMISSION","Drain completed before the snapshotted Copy's destination")
                end
            join
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,descriptor_tail);
            flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

class pdma_disable_admission_race_test extends pdma_admission_race_test;
    `uvm_component_utils(pdma_disable_admission_race_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        expected_cases=12;
        for(int delay=0;delay<expected_cases;delay++) begin
            pdma_task job=single_burst_copy();
            pdma_read_witness tail_;
            flow_.open(job);
            tail_=command_tail(flow_.channel);
            platform.hold_read_begin=job.source_address; platform.hold_read_end=job.source_address+job.length;
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,tail_);
            fork
                flow_.submit();
                begin
                    wait(tail_.observed);
                    repeat(delay) @(posedge env.control.core_clk);
                    flow_.channel.write_reg(flow_.channel.registers.control_block.config_block.enable_reg,0);
                end
            join
            platform.hold_read_end=0;
            foreach(platform.held[i]) platform.held[i].suspend_response=0;
            platform.held.delete();
            repeat(12) @(posedge env.control.core_clk);
            foreach(job.initial_data[i]) if(env.memory.read_byte(job.destination_byte(i))!==job.initial_data[i])
                `uvm_fatal("DISABLE_ADMISSION","A disabled owner issued a payload write")
            if(job.read_fence(env.memory)!==0) `uvm_fatal("DISABLE_ADMISSION","Disabled command reached its Fence")
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,tail_);
            flow_.channel.write_reg(flow_.channel.registers.control_block.config_block.enable_reg,
                1<<flow_.channel.registers.control_block.config_block.enable_reg.enabled_field.get_lsb_pos());
            flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass
