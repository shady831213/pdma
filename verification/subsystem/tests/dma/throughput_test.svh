// Compare the same AXI payload beats and Fence as pdma_zero_delay_long_test.
// Use PF default memory so the VIP sees the same addresses as the driver.
class throughput_test extends control_session;
    `uvm_component_utils(throughput_test)
    local pdma_performance metrics;
    protected string scenario="THROUGHPUT";
    localparam int BYTES=16*1024;

    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    virtual function void configure(subsystem_configuration cfg);
        metrics=new("metrics",this);
        cfg.delay_max=0;
        cfg.memory_default_ready=1;
        cfg.memory_outstanding=32;
        // Two page-aligned payloads, red zones, rings and PF control storage.
        cfg.minimum_heap_bytes=4*BYTES;
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        metrics.attach(platform.target.slave[0].monitor);
    endfunction

    protected virtual task measure(pdma_task_flow flow_,pdma_task job);
        metrics.begin_task(job,clocks.cfg.period_ns[2]*1ns,flow_.channel.next_command_address());
        flow_.submit();
        flow_.expect_fence();
        metrics.finish();
    endtask

    task main_phase(uvm_phase phase);
        pdma_task job=new("aligned");
        pdma_task_flow flow_=platform.pf.channels[0].task_flow(platform.completed);
        phase.raise_objection(this);
        if(clocks.cfg.period_ns[1]!=1 || clocks.cfg.period_ns[2]!=1 ||
            clocks.cfg.jitter[1]!=0 || clocks.cfg.jitter[2]!=0)
            `uvm_fatal("THROUGHPUT","Use --clocks target for the bandwidth test")
        start_session();
        if(`PDMA_CONTEXTS) manage(CREATE,PF,0);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,OK,2'b01);
        flow_.channel.setup();
        job.length=BYTES;
        job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        flow_.open(job);
        bus.work_active=1;
        measure(flow_,job);
        flow_.channel.sync_work_writes();
        flow_.close();
        bus.work_active=0;
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,0,OK,'0);
        flow_.channel.release_rings();
        if(`PDMA_CONTEXTS) manage(DESTROY,PF,0);
        finish_session();
        $display("PDMA_%s_COMPLETE",scenario);
        phase.drop_objection(this);
    endtask
endclass

class throughput_stalled_test extends throughput_test;
    `uvm_component_utils(throughput_stalled_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
        scenario="THROUGHPUT_STALLED";
    endfunction

    // Keep the other grant's PF doorbell B response outstanding while Work
    // submits Copy and observes Fence. The PF still validates its own reply.
    protected virtual task measure(pdma_task_flow flow_,pdma_task job);
        bus.hold_pf_reply=1;
        fork
            command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,1,OK,2'b11);
            begin
                wait(bus.pf.bvalid===1 && bus.pf.bready===0);
                super.measure(flow_,job);
                if(bus.pf.bvalid!==1 || bus.pf.bready!==0)
                    `uvm_fatal("STALL","PF response did not span Copy and Fence")
                @(negedge bus.work_clk);
                bus.hold_pf_reply=0;
            end
        join
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,1,OK,2'b01);
        $display("PDMA_PF_STALL_OK");
    endtask
endclass
