virtual class pdma_reset_test extends pdma_base_test;
    protected bit global_scope;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function pdma_task interrupted_job(); return settings(128); endfunction
    protected virtual task check_pending(pdma_channel channel,Reset reset_reg);
        uvm_reg_data_t busy;
        env.device.driver.read_reg(reset_reg,busy);
        if(busy[reset_reg.request_field.get_lsb_pos()]!==1'b1)
            `uvm_fatal("RESET_DRAIN","Reset acknowledged before outstanding response")
    endtask
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=interrupted_job();
        pdma_channel channel=flow_.channel;
        Reset reset_reg=global_scope ? env.device.driver.registers.reset_reg : env.device.driver.channel_reset_reg(channel);
        flow_.open(job); platform.hold_write=1; platform.held.delete(); flow_.submit();
        wait(platform.held.size()!=0);
        if(global_scope) env.device.driver.request_reset();
        else env.device.driver.request_channel_reset(channel);
        check_pending(channel,reset_reg);
        platform.hold_write=0;
        foreach(platform.held[i]) platform.held[i].suspend_response=0;
        platform.held.delete();
        env.device.cancel(flow_, global_scope);
        job=settings(16); flow_.open(job); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

class pdma_global_reset_mmio_test extends pdma_reset_test;
    `uvm_component_utils(pdma_global_reset_mmio_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); global_scope=1;
    endfunction
    local task check_discovery();
        DmaDiscovery discovery=env.device.registers.discovery_block;
        Capabilities caps=discovery.capabilities_reg;
        uvm_reg_data_t value;
        env.device.driver.read_reg(discovery.channel_num_reg,value);
        if(value!==platform.channel_count)
            `uvm_fatal("DMA_DISCOVERY",$sformatf("Expected %0d channels, read %0h",platform.channel_count,value))
        env.device.driver.read_reg(caps,value);
        if({value[caps.atomic64_field.get_lsb_pos()],value[caps.atomic32_field.get_lsb_pos()]}!=={1'(`PDMA_ATOMIC64),1'(`PDMA_ATOMIC32)})
            `uvm_fatal("DMA_DISCOVERY","Device advertised unsupported atomic operations")
    endtask
    local task reject_write(uvm_reg target,uvm_reg_data_t value);
        uvm_status_e status;
        target.write(status,value,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK)
            `uvm_fatal("RESET_MMIO",$sformatf("%s accepted a write while reset was draining",target.get_full_name()))
    endtask
    protected virtual task check_pending(pdma_channel channel,Reset reset_reg);
        Switch irq_enable=env.device.driver.registers.irq_enable_reg;
        uvm_reg_data_t saved,observed;
        uvm_status_e status;
        super.check_pending(channel,reset_reg);
        check_discovery();
        foreach(env.device.driver.channels[i]) begin
            pdma_channel ch=env.device.driver.channels[i];
            uvm_reg stable_regs[$]='{ch.registers.command_block.base_reg,
                ch.registers.event_block.base_reg,ch.registers.command_block.producer_reg,
                ch.registers.event_block.consumer_reg};
            foreach(stable_regs[r]) begin
                ch.read_reg(stable_regs[r],saved);
                reject_write(stable_regs[r],saved);
                ch.read_reg(stable_regs[r],observed);
                if(saved!==observed) `uvm_fatal("RESET_MMIO","Blocked channel register changed")
            end
            reject_write(ch.registers.control_block.recovery_block.resume_reg,1);
            reject_write(ch.registers.control_block.irq_block.trap_ack_reg,1);
            env.device.driver.write_reg(env.device.driver.channel_reset_reg(ch),0);
        end
        env.device.driver.read_reg(irq_enable,saved);
        irq_enable.write(status,saved^(1<<irq_enable.enabled_field.get_lsb_pos()),UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("RESET_MMIO","IRQ configuration write succeeded during device reset")
        env.device.driver.read_reg(irq_enable,observed);
        if(observed!==saved) `uvm_fatal("RESET_MMIO","Rejected IRQ configuration write changed the register")
        env.device.driver.write_reg(reset_reg,0);
        super.check_pending(channel,reset_reg);
        env.device.driver.request_reset();
        super.check_pending(channel,reset_reg);
    endtask
    virtual task run_scenario();
        uvm_reg_data_t observed;
        check_discovery();
        super.run_scenario();
        check_discovery();
        env.device.driver.read_reg(env.device.driver.registers.irq_enable_reg,observed);
        if(observed!==0) `uvm_fatal("RESET_MMIO","Device reset did not clear IRQ enable")
        env.device.driver.enable_notifications();
        env.device.driver.read_reg(env.device.driver.registers.irq_enable_reg,observed);
        if(observed!==1) `uvm_fatal("RESET_MMIO","IRQ configuration did not reopen after reset")
    endtask
endclass

class pdma_channel_reset_test extends pdma_reset_test;
    `uvm_component_utils(pdma_channel_reset_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); global_scope=0;
    endfunction
endclass

class pdma_dma_reset_test extends pdma_reset_test;
    `uvm_component_utils(pdma_dma_reset_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); global_scope=1;
    endfunction
endclass

class pdma_global_reset_peer_test extends pdma_reset_test;
    `uvm_component_utils(pdma_global_reset_peer_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); global_scope=1;
    endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); expected_cases=platform.channel_count;
    endfunction
    virtual task run_scenario();
        super.run_scenario();
        for(int i=1;i<platform.channel_count;i++) begin
            pdma_task_flow flow_=env.device.task_flow(i);
            uvm_reg_data_t enabled;
            flow_.open(settings(64));
            flow_.channel.read_reg(flow_.channel.registers.control_block.config_block.enable_reg,enabled);
            if(!enabled[flow_.channel.registers.control_block.config_block.enable_reg.enabled_field.get_lsb_pos()])
                `uvm_fatal("GLOBAL_RESET_RECONFIGURATION","Fresh peer work retained stale pre-reset software configuration")
            flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

class pdma_global_irq_owner_test extends pdma_base_test;
    `uvm_component_utils(pdma_global_irq_owner_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        pdma_channel channel=flow_.channel;
        uvm_reg_data_t mask;
        env.device.driver.write_reg(env.device.driver.registers.irq_enable_reg,0);
        env.device.driver.request_channel_reset(channel); env.device.driver.finish_channel_reset(channel);
        flow_.open(settings(64));
        env.device.driver.read_reg(env.device.driver.registers.irq_enable_reg,mask);
        if(mask!=0) `uvm_fatal("GLOBAL_IRQ_OWNER","Channel reconfiguration changed the device notification mask")
        flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

class pdma_fill_reset_test extends pdma_reset_test;
    `uvm_component_utils(pdma_fill_reset_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function pdma_task interrupted_job();
        pdma_pattern_task job=new;
        job.length=3*pdma_configuration::COPY_BURST_BYTES;
        job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        return job;
    endfunction
endclass

// Sweep reset across the faulting R and core receipt on every physical owner.
class pdma_reset_fault_edge_test extends pdma_base_test;
    `uvm_component_utils(pdma_reset_fault_edge_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.delay_max=0; platform.memory_default_ready=1; platform.memory_outstanding=8;
        clocks.select_mode("target"); clocks.jitter='{default:0}; clocks.period_ns[1]=16*clocks.period_ns[2];
    endfunction
    virtual task run_scenario();
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        expected_cases=9*platform.channel_count;
        foreach(env.device.channels[owner]) begin
            pdma_task_flow flow_=env.device.task_flow(owner);
            for(int skew=0;skew<=8;skew++) begin
                pdma_task job=single_burst_copy();
                pdma_read_witness terminal=new;
                int old_faults=platform.injected;
                job.expect_payload_unchanged=1;
                flow_.open(job); terminal.address=job.source_address;
                uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,terminal);
                inject(0,1,terminal.address); flow_.submit();
                wait(terminal.observed);
                repeat(skew) @(posedge env.control.core_clk);
                env.device.driver.request_channel_reset(flow_.channel);
                if(platform.injected!=old_faults+1 || job.read_fence(env.memory)!==0)
                    `uvm_fatal("FAULT_RESET_EDGE","Missing fault or unexpected successor Fence")
                env.device.cancel(flow_); platform.fault_enabled=0;
                uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,terminal);
                cases++;
            end
            flow_.open(single_burst_copy()); flow_.submit(); flow_.expect_fence(); flow_.close();
        end
    endtask
endclass

// Hold B so global reset has live debt. Move reset through the rest of the
// burst train while reads can still be converted to write requests.
class pdma_global_reset_stream_test extends pdma_base_test;
    `uvm_component_utils(pdma_global_reset_stream_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.delay_max=0; platform.memory_default_ready=1;
    endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        expected_cases=2*pdma_configuration::COPY_BURST_BEATS;
        for(int skew=0;skew<expected_cases;skew++) begin
            pdma_task job=settings((`PDMA_COPY_SLOTS+1)*pdma_configuration::COPY_BURST_BYTES);
            uvm_reg_data_t busy;
            job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
            flow_.open(job); platform.hold_write=1; flow_.submit();
            wait(platform.held.size()!=0);
            repeat(skew) @(posedge env.control.core_clk);
            env.device.driver.request_reset();
            env.device.driver.read_reg(env.device.driver.registers.reset_reg,busy);
            if(busy!==1 || job.read_fence(env.memory)!==0)
                `uvm_fatal("LIVE_RESET","Global reset or Fence finished before the held write response")
            platform.hold_write=0;
            foreach(platform.held[i]) platform.held[i].suspend_response=0;
            platform.held.delete();
            env.device.cancel(flow_, 1);
            flow_.open(single_burst_copy()); flow_.submit(); flow_.expect_fence(); flow_.close();
            cases++;
        end
    endtask
endclass
