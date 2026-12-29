class pdma_aligned_copy_test extends pdma_base_test;
    `uvm_component_utils(pdma_aligned_copy_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); expected_cases=4;
    endfunction
    virtual task run_scenario();
        for(int i=0;i<4;i++) begin
            pdma_task_flow flow_=env.device.task_flow();
            pdma_task job=settings((i+1)*64);
            job.payload_alignment=pdma_configuration::MEMORY_BEAT_BYTES;
            flow_.open(job); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

// Exercise every full-width INCR length the endpoint can issue. Align both
// buffers so a 4 KiB boundary cannot split the requested burst.
class pdma_burst_lengths_test extends pdma_base_test;
    `uvm_component_utils(pdma_burst_lengths_test)
    localparam int unsigned BEAT=pdma_configuration::MEMORY_BEAT_BYTES;
    localparam int unsigned PAGE_BEATS=pdma_configuration::AXI_BOUNDARY_BYTES/BEAT;
    localparam int unsigned MAX_BEATS=pdma_configuration::COPY_BURST_BEATS<PAGE_BEATS ?
        pdma_configuration::COPY_BURST_BEATS : PAGE_BEATS;
    function new(string name,uvm_component parent);
        super.new(name,parent); expected_cases=MAX_BEATS;
    endfunction
    virtual task run_scenario();
        for(int beats=1;beats<=MAX_BEATS;beats++) begin
            pdma_task_flow flow_=env.device.task_flow();
            pdma_task job=settings(beats*BEAT);
            job.payload_alignment=1<<$clog2(job.length);
            flow_.open(job); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

class pdma_random_copy_test extends pdma_base_test;
    `uvm_component_utils(pdma_random_copy_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); expected_cases=20;
    endfunction
    virtual task run_scenario();
        for(int i=0;i<20;i++) begin
            pdma_task_flow flow_=env.device.task_flow();
            pdma_task job=settings(0,1);
            flow_.open(job); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

class pdma_last_lane_copy_test extends pdma_base_test;
    `uvm_component_utils(pdma_last_lane_copy_test)
    localparam int unsigned BEAT=pdma_configuration::MEMORY_BEAT_BYTES;
    function new(string name,uvm_component parent); super.new(name,parent); expected_cases=2; endfunction
    virtual task run_scenario();
        for(int last_source=0;last_source<=1;last_source++) begin
            pdma_task_flow flow_=env.device.task_flow();
            pdma_task job=new;
            job.max_length=2*BEAT+1;
            if(!job.randomize() with {
                length==2*BEAT+1; cross_page==0;
                source_lane==(local::last_source ? BEAT-1 : 0);
                dest_lane==(local::last_source ? 0 : BEAT-1);
            }) `uvm_fatal("LAST_LANE_CONFIG","Cannot generate a Copy at the final byte lane")
            job.payload_alignment=BEAT;
            flow_.open(job);
            if(job.source_address%BEAT!=job.source_lane || job.dest_address%BEAT!=job.dest_lane)
                `uvm_fatal("LAST_LANE_ADDRESS","Allocated payload does not exercise the selected lanes")
            flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

// Disable while the payload R is outstanding. Returning the bytes may fill a
// local row, but must not issue the corresponding write until software enables
// this channel again. Reset can instead discard the retained work.
class pdma_copy_enable_stall_test extends pdma_base_test;
    `uvm_component_utils(pdma_copy_enable_stall_test)
    protected bit reset_disabled;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=single_burst_copy();
        pdma_read_witness first=new;
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        Switch enable_reg=flow_.channel.registers.control_block.config_block.enable_reg;
        uvm_reg_data_t value;
        flow_.open(job);
        first.address=job.source_address;
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,first);
        platform.hold_read_begin=job.source_address; platform.hold_read_end=job.source_address+job.length;
        flow_.submit();
        wait(platform.held.size()==1);
        flow_.channel.write_reg(enable_reg,0);
        platform.hold_read_end=0; platform.held[0].suspend_response=0;
        wait(first.observed);
        repeat(4) begin
            flow_.channel.read_reg(enable_reg,value);
            if(value!==0 || job.read_fence(env.memory)!==0) `uvm_fatal("DISABLED_COPY","Copy completed while disabled")
            foreach(job.initial_data[i])
                if(env.memory.read_byte(job.dest_address+i)!==job.initial_data[i])
                    `uvm_fatal("DISABLED_COPY","Payload was written while disabled")
        end
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,first);
        if(reset_disabled) begin
            env.device.driver.request_channel_reset(flow_.channel); env.device.cancel(flow_);
            flow_.open(single_burst_copy()); flow_.submit();
        end else flow_.channel.write_reg(enable_reg,1<<enable_reg.enabled_field.get_lsb_pos());
        flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

class pdma_copy_disabled_reset_test extends pdma_copy_enable_stall_test;
    `uvm_component_utils(pdma_copy_disabled_reset_test)
    function new(string name,uvm_component parent); super.new(name,parent); reset_disabled=1; endfunction
endclass
