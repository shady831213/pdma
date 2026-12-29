class pdma_sg_endpoints_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_endpoints_test)
    function new(string name,uvm_component parent); super.new(name,parent); expected_cases=4; endfunction
    virtual task run_scenario();
        for(int mode=0;mode<4;mode++) begin
            pdma_task_flow flow_=env.device.task_flow();
            pdma_sg_task job=new;
            job.source_sg=mode[0]; job.dest_sg=mode[1];
            flow_.open(job); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

class pdma_sg_validation_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_validation_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); expected_cases=2*platform.channel_count;
    endfunction
    virtual task run_scenario();
        foreach(env.device.channels[i]) check_validation(i);
    endtask
    local task check_validation(int owner);
        for(int fail_read=0;fail_read<2;fail_read++) begin
            pdma_task_flow flow_=env.device.task_flow(owner);
            pdma_sg_task job=new;
            job.short_destination=!fail_read;
            job.expect_payload_unchanged=1;
            flow_.open(job);
            // Make even an early source payload read observable before the late validation error.
            env.memory.release_regions(job.source_buffer.allocation.get_s_addr());
            if(fail_read) inject(0,1,job.tables[1].address+job.SECOND*SEGMENT_SIZE);
            flow_.submit();
            flow_.expect_error(fail_read ? EVENT_CODE_LISTREADERROR : EVENT_CODE_LENGTHMISMATCH);
            platform.fault_enabled=0; env.device.driver.reset_channel(flow_.channel); flow_.close(); cases++;
        end
    endtask
endclass

class pdma_sg_recovery_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_recovery_test)
    function new(string name,uvm_component parent); super.new(name,parent); expected_cases=2; endfunction
    virtual task run_scenario();
        for(int reset_instead=0;reset_instead<2;reset_instead++) begin
            pdma_task_flow flow_=env.device.task_flow();
            pdma_sg_task job=new;
            int unsigned boundary=job.first_length(1);
            flow_.open(job);
            inject(1,1,job.destination_byte(boundary));
            flow_.submit(); flow_.expect_fault();
            for(int i=0;i<boundary;i++)
                if(env.memory.read_byte(job.destination_byte(i))!==job.expected[i])
                    `uvm_fatal("SG_PREFIX","Earlier span did not finish before the fault")
            if(platform.channel_count>1) begin
                pdma_task_flow peer=env.device.task_flow(1);
                peer.open(settings(64)); peer.submit(); peer.expect_fence(); peer.close();
            end
            platform.fault_enabled=0;
            if(reset_instead) begin
                env.device.driver.request_channel_reset(flow_.channel); env.device.cancel(flow_);
                flow_.open(settings(64)); flow_.submit();
            end else begin
                for(int i=boundary;i<job.length;i++) env.memory.write_byte(job.address_at(0,i),~job.expected[i]);
                flow_.channel.resume_task();
            end
            flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass

class pdma_sg_error_prefix_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_error_prefix_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); expected_cases=2*platform.channel_count;
    endfunction
    virtual task run_scenario();
        foreach(env.device.channels[ch]) begin
            check_prefix(ch,0);
            check_prefix(ch,1);
        end
    endtask
    local task check_prefix(int owner,bit writing);
        localparam int BEAT=pdma_configuration::MEMORY_BEAT_BYTES;
        localparam int PAGE_BYTES=pdma_configuration::AXI_BOUNDARY_BYTES;
        pdma_task_flow flow_=env.device.task_flow(owner);
        pdma_sg_task job=new;
        // A read fails as soon as the second span starts. A write fails at
        // its next 4 KiB boundary, after that span's previous B responses.
        int offset=writing ? BEAT+PAGE_BYTES : BEAT;
        job.source_sg=!writing; job.dest_sg=writing;
        job.source_first=BEAT; job.dest_first=BEAT;
        job.length=offset+BEAT; job.payload_alignment=PAGE_BYTES;
        job.expected_error_prefix=offset;
        flow_.open(job);
        inject(writing,0,job.address_at(writing,offset));
        flow_.submit();
        flow_.expect_error(writing ? EVENT_CODE_WRITEERROR : EVENT_CODE_READERROR);
        platform.fault_enabled=0;
        env.device.driver.reset_channel(flow_.channel); flow_.close(); cases++;
    endtask
endclass

// Disable between the first two metadata words of an already accepted Copy.
// The original R can drain while new metadata ARs owe channel enable.
class pdma_sg_enable_stall_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_enable_stall_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_sg_task job=new;
        pdma_read_witness first=new, second=new;
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        uvm_reg enable_reg=flow_.channel.registers.control_block.config_block.enable_reg;
        int word_bytes=pdma_configuration::MEMORY_BEAT_BYTES<8 ? pdma_configuration::MEMORY_BEAT_BYTES : 8;
        flow_.open(job);
        first.address=job.tables[0].address+job.START*SEGMENT_SIZE;
        second.address=first.address+word_bytes;
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,first);
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,second);
        platform.hold_read_begin=first.address; platform.hold_read_end=second.address;
        flow_.submit();
        wait(platform.held.size()==1);
        flow_.channel.write_reg(enable_reg,0);
        platform.hold_read_end=0; platform.held[0].suspend_response=0;
        wait(first.observed);
        // Frontdoor reads let the returned word cross back to the walker.
        repeat(4) begin
            uvm_reg_data_t value;
            flow_.channel.read_reg(enable_reg,value);
            if(value!==0 || second.accepted || job.read_fence(env.memory)!==0)
                `uvm_fatal("SG_ENABLE","Disabled channel issued the next SG read or completed")
        end
        flow_.channel.write_reg(enable_reg,1<<flow_.channel.registers.control_block.config_block.enable_reg.enabled_field.get_lsb_pos());
        flow_.expect_fence();
        if(!second.observed) `uvm_fatal("SG_ENABLE","Copy completed without the second SG word after re-enable")
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,first);
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,second);
        platform.held.delete(); flow_.close(); cases++;
    endtask
endclass

// A zero length bypasses both list walks. Neither list address is mapped.
class pdma_zero_length_sg_test extends pdma_base_test;
    `uvm_component_utils(pdma_zero_length_sg_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=settings(16);
        CopyCommand_t copy;
        ScatterGatherEndpoint_t list='0;
        Command_t records[$];
        job.length=0; job.expect_payload_unchanged=1; flow_.open(job);
        copy=CopyCommand_t'(job.command_record());
        ScatterGatherEndpoint_set_count(list,1);
        CopyCommand_set_options(copy,(1<<COPYCOMMAND_OPTIONS_SOURCE_MODE_LSB) | (1<<COPYCOMMAND_OPTIONS_DESTINATION_MODE_LSB));
        CopyCommand_set_source(copy,list); CopyCommand_set_destination(copy,list);
        records.push_back(Command_t'(copy)); records.push_back(job.fence_record());
        flow_.submit_records(records); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass
