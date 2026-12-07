// A fault at the head can arrive after the next write has already issued.
// Preserve legal same-ID B order while holding responses long enough to
// guarantee this overlap whenever the configured window and bus allow it.
class pdma_fill_late_receipt_test extends pdma_base_test;
    `uvm_component_utils(pdma_fill_late_receipt_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.memory_outstanding=2;
    endfunction
    virtual task run_scenario();
        localparam int PAGE=pdma_configuration::AXI_BOUNDARY_BYTES;
        localparam int BURST=pdma_configuration::COPY_BURST_BYTES<PAGE ? pdma_configuration::COPY_BURST_BYTES : PAGE;
        localparam int IN_FLIGHT=(`PDMA_COPY_SLOTS>1 && `PDMA_WRITE_OUTSTANDING>1) ? 2 : 1;
        pdma_task_flow flow_=env.device.task_flow();
        pdma_pattern_task job=new;
        job.length=(`PDMA_COPY_SLOTS+2)*BURST;
        job.payload_alignment=PAGE;
        flow_.open(job);
        inject(1,1,job.dest_address);
        platform.hold_write=1;
        flow_.submit();
        wait(platform.held.size()>=IN_FLIGHT);
        platform.hold_write=0;
        foreach(platform.held[i]) platform.held[i].suspend_response=0;
        platform.held.delete();
        flow_.expect_fault();
        for(int i=0;i<BURST;i++)
            if(env.memory.read_byte(job.dest_address+i)!==job.initial_data[i])
                `uvm_fatal("FILL_FAULT","The faulting head write changed memory")
        if(IN_FLIGHT==2) begin
            if(env.memory.read_byte(job.dest_address+BURST)!==job.expected[BURST])
                `uvm_fatal("FILL_SUFFIX","The outstanding successor write did not finish before suspension")
            // All accepted returns have drained. A replay of the successful
            // successor would overwrite this byte after the owner resumes.
            job.expected[BURST]=~job.expected[BURST];
            env.memory.write_byte(job.dest_address+BURST,job.expected[BURST]);
        end
        platform.fault_enabled=0;
        flow_.channel.resume_task(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass
