// Coordinated platform reset: the AXI peer sees the same bus reset as the DUT.
// Software reset cannot cancel an accepted AR and is tested separately.
class pdma_active_power_cycle_test extends pdma_base_test;
    `uvm_component_utils(pdma_active_power_cycle_test)
    local pdma_task_flow interrupted;
    local pdma_read_witness probe;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.memory_outstanding=`PDMA_READ_OUTSTANDING;
        expected_cases=platform.channel_count;
    endfunction
    virtual task reset_phase(uvm_phase phase);
        if(interrupted!=null) begin
            phase.raise_objection(this);
            wait(!env.control.reg_rst_n || !env.control.core_rst_n || !env.control.bus_rst_n);
            #1step; // Sample after all continuous port connections have settled.
            if({env.control.reg_rst_n,env.control.core_rst_n,env.control.bus_rst_n}!==3'b000)
                `uvm_fatal("PLATFORM_RESET","Cold reset with outstanding traffic did not assert across all domains")
            phase.drop_objection(this);
        end
    endtask
    virtual task main_phase(uvm_phase phase);
        // These allocations outlive reset; ordinary per-test main teardown
        // would drain the very work which must still be in flight at POR.
        phase.raise_objection(this);
        run_scenario();
        phase.drop_objection(this);
    endtask
    virtual task run_scenario();
        localparam int PAGE=pdma_configuration::AXI_BOUNDARY_BYTES;
        localparam int BURST=pdma_configuration::COPY_BURST_BYTES<PAGE ? pdma_configuration::COPY_BURST_BYTES : PAGE;
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        if(env.control.maint_status!==Status_Idle || env.control.maint_failed!=='0 || env.control.maint_ready!==1)
            `uvm_fatal("ACTIVE_POR","Platform reboot retained an old maintenance operation")
        if(interrupted!=null) begin
            pdma_channel ch=interrupted.channel;
            uvm_reg_data_t producer;
            platform.hold_read_end=0;
            platform.held.delete(); // Bus reset canceled these pre-reset VIP responses.
            ch.read_reg(ch.registers.event_block.producer_reg,producer);
            if(producer!==0 || interrupted.job.read_fence(env.memory)!==0)
                `uvm_fatal("ACTIVE_POR","Abandoned work published an event or Fence")
            env.device.cancel(interrupted, 1);
            // Exercise fresh AXI traffic with the same owner and reused IDs.
            interrupted.open(settings()); interrupted.submit(); interrupted.expect_fence(); interrupted.close();
            env.device.driver.release_channel(ch); interrupted=null; cases++;
        end
        if(cases<expected_cases) begin
            pdma_task job=settings(`PDMA_COPY_SLOTS*BURST);
            job.payload_alignment=PAGE;
            job.source_context=~platform.ring_context;
            job.expect_payload_unchanged=1;
            interrupted=env.device.task_flow(cases);
            interrupted.channel.setup();
            interrupted.open(job);
            probe=new; probe.address=job.source_address;
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,probe);
            platform.hold_read_begin=job.source_address;
            platform.hold_read_end=job.source_address+job.length;
            interrupted.submit();
            wait(probe.accepted);
            env.control.request_maintenance(0,job.source_context,1<<cases);
            if(env.control.maint_status!==Status_Busy || env.control.maint_ready!==0 || probe.observed)
                `uvm_fatal("ACTIVE_POR","Drain did not retain the Copy with an outstanding payload read")
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,probe);
        end
    endtask
    virtual task post_main_phase(uvm_phase phase);
        if(interrupted!=null) phase.jump(uvm_reset_phase::get());
    endtask
endclass
