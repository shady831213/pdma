virtual class pdma_window_fault_test extends pdma_base_test;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
        expected_cases=2*platform.channel_count;
    endfunction
    virtual task run_scenario();
        localparam int BURST=pdma_configuration::COPY_BURST_BYTES;
        for(int wr=0;wr<2;wr++) foreach(env.device.channels[ch]) begin
            // Fault after at least one window of aligned payload, at a
            // seed-selected burst. Software uses only addresses and FaultStatus.
            fault(ch,wr,(2*`PDMA_COPY_SLOTS+1)*BURST);
        end
    endtask
    protected task fault(int ch,bit writing,int bytes,int offset=-1);
        pdma_task_flow flow_=env.device.task_flow(ch);
        pdma_task job=settings(bytes);
        if(offset<0) offset=(`PDMA_COPY_SLOTS+$urandom_range(`PDMA_COPY_SLOTS-1))*pdma_configuration::COPY_BURST_BYTES;
        job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        flow_.open(job);
        inject(writing,1,(writing ? job.dest_address : job.source_address)+offset);
        flow_.submit(); flow_.expect_fault();
        platform.fault_enabled=0;
        recover(flow_,writing,offset); cases++;
    endtask
    pure virtual task recover(pdma_task_flow flow_,bit writing,int offset);
endclass

class pdma_window_replay_test extends pdma_window_fault_test;
    `uvm_component_utils(pdma_window_replay_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task recover(pdma_task_flow flow_,bit writing,int offset);
        if(writing) env.memory.write_byte(flow_.job.source_address+offset,~flow_.job.expected[offset]);
        flow_.channel.resume_task(); flow_.expect_fence(); flow_.close();
    endtask
endclass

// Sweep every write in the first window. Mutating the source while parked
// checks that each retained row supplies its original data on replay.
class pdma_window_write_replay_test extends pdma_window_replay_test;
    `uvm_component_utils(pdma_window_write_replay_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        localparam int BURST=pdma_configuration::COPY_BURST_BYTES;
        expected_cases=`PDMA_COPY_SLOTS*platform.channel_count;
        foreach(env.device.channels[ch]) for(int row=0;row<`PDMA_COPY_SLOTS;row++)
            fault(ch,1,`PDMA_COPY_SLOTS*BURST,row*BURST);
    endtask
endclass

class pdma_window_reset_test extends pdma_window_fault_test;
    `uvm_component_utils(pdma_window_reset_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task recover(pdma_task_flow flow_,bit writing,int offset);
        pdma_task replacement=settings(flow_.job.length);
        replacement.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        env.device.driver.request_channel_reset(flow_.channel);
        env.device.cancel(flow_);
        // Reprogram the same rings and overwrite every burst row with fresh work.
        flow_.open(replacement);
        flow_.submit(); flow_.expect_fence(); flow_.close();
    endtask
endclass
