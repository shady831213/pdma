// A late B can succeed while a different burst has frozen the Copy window.
// A subsequent permanent B error must still report those preceding bytes.
class pdma_copy_error_prefix_test extends pdma_base_test;
    `uvm_component_utils(pdma_copy_error_prefix_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.memory_outstanding=8;
    endfunction
    virtual task run_scenario();
        localparam int PAGE=pdma_configuration::AXI_BOUNDARY_BYTES;
        localparam int BURST=pdma_configuration::COPY_BURST_BYTES<PAGE ? pdma_configuration::COPY_BURST_BYTES : PAGE;
        localparam bit OVERLAP=`PDMA_COPY_SLOTS>=4 && `PDMA_WRITE_OUTSTANDING>=2;
        localparam int LAST=OVERLAP ? 3 : 1;
        pdma_task_flow flow_=env.device.task_flow();
        pdma_task job=settings(LAST*BURST+pdma_configuration::MEMORY_BEAT_BYTES);
        pdma_read_witness probe=new;
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        job.payload_alignment=PAGE; job.expected_error_prefix=BURST;
        flow_.open(job);
        inject(1,0,job.dest_address+BURST);
        if(OVERLAP) begin
            // One beat at the end, so the observer witnesses the entire R return.
            probe.address=job.source_address+LAST*BURST;
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,probe);
            inject(0,1,probe.address);
            platform.hold_write=1;
        end
        flow_.submit();
        if(OVERLAP) begin
            wait(probe.observed && platform.held.size()>=2 && platform.injected>=2);
            platform.hold_write=0;
            foreach(platform.held[i]) platform.held[i].suspend_response=0;
            platform.held.delete();
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,probe);
        end
        flow_.expect_error(EVENT_CODE_WRITEERROR);
        platform.fault_enabled=0; env.device.driver.reset_channel(flow_.channel); flow_.close();
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass
