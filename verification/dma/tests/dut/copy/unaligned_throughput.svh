// Keep the aligned full-strobe oracle intact. Count useful bytes and physical
// beats separately when the ends of a retained row occupy different lanes.
class pdma_unaligned_performance extends pdma_performance;
    localparam int unsigned WORD=pdma_configuration::MEMORY_BEAT_BYTES;
    localparam int unsigned PAGE=pdma_configuration::AXI_BOUNDARY_BYTES;
    localparam int unsigned ROW=pdma_configuration::COPY_BURST_BEATS;
    int unsigned useful[2];
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void beat(bit writing,svt_axi_transaction item);
        longint unsigned start_;
        int unsigned unit;
        if(!enabled) return;
        start_=writing ? job.dest_address : job.source_address;
        if(item.addr<start_ || item.addr-start_>=job.length) return;
        unit=1<<item.burst_size;
        if(writing) begin
            int unsigned i;
            if(!write_beats.exists(item.addr)) write_beats[item.addr]=0;
            i=write_beats[item.addr]++;
            if(i>=item.wstrb.size()) `uvm_fatal("DRE_STROBE","Missing write beat")
            useful[1]+=$countones(item.wstrb[i][WORD-1:0]);
        end else begin
            if(!read_beats.exists(item.addr)) read_beats[item.addr]=0;
            useful[0]+=unit-(read_beats[item.addr]==0 ? item.addr%unit : 0);
            read_beats[item.addr]++;
        end
        if(beats[writing]++==0) first[writing]=$realtime;
        last[writing]=$realtime;
    endfunction
    virtual function void finish(int unsigned write_latency_budget=0,bit concurrent_channels=0);
        int unsigned ideal=(job.length+WORD-1)/WORD;
        int unsigned bulk=ROW>1 ? ROW-1 : 1;
        int unsigned pages=(job.length+PAGE-1)/PAGE;
        // A misaligned row can cost one extra W beat. Exact reads at a
        // destination page cut may use one short transfer per size.
        int unsigned tail=(pages+1)*($clog2(WORD)+1);
        int unsigned read_bound=ideal+tail;
        int unsigned write_bound=read_bound+(ideal+bulk-1)/bulk+pages;
        int elapsed=cycles(fence_at-descriptor_at);
        if(!enabled || descriptor_at==0 || fence_at<=descriptor_at ||
           useful[0]!=job.length || useful[1]!=job.length)
            `uvm_fatal("DRE_BYTES",$sformatf("Expected %0d useful bytes, read=%0d written=%0d",
                job.length,useful[0],useful[1]))
        if(beats[0]>read_bound || beats[1]>write_bound)
            `uvm_fatal("DRE_BEATS",$sformatf("Read %0d/%0d, write %0d/%0d",
                beats[0],read_bound,beats[1],write_bound))
        // Bound whole-task elapsed time as well as utilization. The
        // descriptor and Fence overhead is charged once for the whole job.
        if(elapsed>write_bound+2*tail+128+write_latency_budget)
            `uvm_fatal("DRE_RATE",$sformatf("Descriptor to Fence took %0d cycles",elapsed))
        `uvm_info("DRE_THROUGHPUT",$sformatf("bytes=%0d width=%0d R=%0d W=%0d descriptor_to_fence_cycles=%0d bytes_per_cycle=%0.4f",
            job.length,8*WORD,beats[0],beats[1],elapsed,real'(job.length)/elapsed),UVM_NONE)
        enabled=0;
    endfunction
endclass

class pdma_unaligned_throughput_test extends pdma_throughput_test;
    `uvm_component_utils(pdma_unaligned_throughput_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function pdma_performance make_monitor();
        pdma_unaligned_performance result=new("performance",this);
        return result;
    endfunction
    virtual function pdma_task transfer();
        pdma_task job=settings(transfer_bytes);
        job.source_lane=1;
        job.dest_lane=pdma_configuration::MEMORY_BEAT_BYTES-1;
        return job;
    endfunction
endclass
