// Two aligned, noncontiguous spans. Attribute only the gap at the actual
// address discontinuity to walking the lists. A gap inside either span fails.
class pdma_sg_performance extends pdma_performance;
    pdma_sg_task sg;
    int unsigned transitions[2], descriptor_starts, list_bytes[2][3], boundary_bytes[2][3];
    realtime first_boundary_ar, last_boundary_ar, first_payload_after;
    bit reading_second_span;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    protected virtual function bit starts_next_span(bit writing,svt_axi_transaction item);
        if(beats[writing]*pdma_configuration::MEMORY_BEAT_BYTES!=sg.first_length(writing)) return 0;
        if(item.addr!=sg.address_at(writing,sg.first_length(writing)))
            `uvm_fatal("SG_SPAN_ADDRESS","Next span did not begin at its declared address")
        transitions[writing]++;
        if(!writing) begin
            reading_second_span=1;
            first_payload_after=$realtime;
        end
        return 1;
    endfunction
    virtual function void read_address(svt_axi_transaction item);
        super.read_address(item);
        if(!enabled) return;
        if(item.addr==command_address) descriptor_starts++;
        foreach(sg.tables[side]) begin
            // The fixture places the selected first, empty and final entries
            // consecutively, starting after one unused prefix entry.
            longint unsigned base=sg.tables[side].address+SEGMENT_SIZE;
            if(item.addr>=base && item.addr<base+3*SEGMENT_SIZE) begin
                int entry=(item.addr-base)/SEGMENT_SIZE;
                int bytes=item.burst_length*(1<<int'(item.burst_size));
                list_bytes[side][entry]+=bytes;
                if(beats[0]!=0 && !reading_second_span) begin
                    boundary_bytes[side][entry]+=bytes;
                    if(first_boundary_ar==0) first_boundary_ar=$realtime;
                    last_boundary_ar=$realtime;
                end
            end
        end
    endfunction
    function void check_walk();
        if(descriptor_starts!=1 || transitions[0]!=1 || transitions[1]!=1)
            `uvm_fatal("SG_SPAN_COUNT","Expected one command fetch and two spans in each direction")
        // The implemented walker validates both lists before payload, then
        // streams them again. Repeating either walk per burst is a regression.
        foreach(list_bytes[s,e]) if(list_bytes[s][e]!=2*SEGMENT_SIZE)
            `uvm_fatal("SG_LIST_TRAFFIC",$sformatf("side=%0d entry=%0d bytes=%0d",s,e,list_bytes[s][e]))
        foreach(boundary_bytes[s,e]) if(boundary_bytes[s][e]!=(e==0 ? 0 : SEGMENT_SIZE))
            `uvm_fatal("SG_BOUNDARY_TRAFFIC",$sformatf("side=%0d entry=%0d bytes=%0d",s,e,boundary_bytes[s][e]))
        begin
            int unsigned limit;
            if($value$plusargs("PDMA_SG_SPAN_BUDGET=%d",limit) &&
                (span_idle[0]>limit || span_idle[1]>limit))
                `uvm_fatal("SG_SPAN_LATENCY",$sformatf("R/W gaps %0d/%0d exceed %0d bus cycles",span_idle[0],span_idle[1],limit))
        end
        `uvm_info("SG_SPAN_GAP",$sformatf("read_cycles=%0d write_cycles=%0d first_to_last_metadata_AR=%0.0f last_AR_to_next_payload_R=%0.0f",
            span_idle[0],span_idle[1],(last_boundary_ar-first_boundary_ar)/period,(first_payload_after-last_boundary_ar)/period),UVM_NONE)
    endfunction
endclass

class pdma_sg_throughput_test extends pdma_throughput_test;
    `uvm_component_utils(pdma_sg_throughput_test)
    pdma_sg_performance sg_monitor;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function pdma_performance make_monitor();
        sg_monitor=new("performance",this);
        return sg_monitor;
    endfunction
    virtual function pdma_task transfer();
        pdma_sg_task job=new;
        job.length=transfer_bytes;
        job.source_first=job.length/2;
        job.dest_first=job.source_first;
        sg_monitor.sg=job;
        return job;
    endfunction
    virtual task run_scenario();
        super.run_scenario();
        sg_monitor.check_walk();
    endtask
endclass
