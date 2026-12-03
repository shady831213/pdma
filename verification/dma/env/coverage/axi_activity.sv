// Optional transaction-level measurements at the external memory pins. Compare
// accepted addresses with terminal responses; an early final R or B completes
// the oldest transfer of that ID even when older transfers of other IDs remain.
module pdma_axi_activity #(parameter int ID_BITS=1) (
    input logic clk, rst_n, ar, aw, r, rlast, b,
    input logic [ID_BITS-1:0] arid, awid, rid, bid,
    input logic [5:0] atop,
    input logic [7:0] awlen,
    input logic [2:0] awsize,
    input logic [1:0] awburst, rresp, bresp,
    input logic [3:0] awaddr_low
);
    typedef bit [ID_BITS-1:0] id_t;
    id_t read_ids[$], write_ids[$], previous_rid;
    bit enabled=$test$plusargs("PDMA_AXI_ACTIVITY"), unfinished_burst;
    int unsigned read_peak, write_peak, r_overtakes, b_overtakes, r_interleaves;
    bit [(1<<ID_BITS)-1:0] partial_reads;
    int unsigned partial_read_peak;

    function automatic int retire(ref id_t issued[$], input id_t id);
        foreach(issued[i]) if(issued[i]==id) begin
            issued.delete(i);
            return int'(i!=0);
        end
        $fatal(1,"AXI_ACTIVITY_UNOWNED_ID id=%0d",id);
        return 0;
    endfunction

    // Trace only accepted transfers in the directed atomic scenarios. AR and
    // ordinary AW are needed to attribute R and B to the correct issuer.
    bit atomic_trace=$test$plusargs("PDMA_AXI_ATOMIC");
    initial if(atomic_trace) forever begin
        @(posedge clk);
        if(!rst_n) $display("PDMA_AXI_PIN RESET");
        else begin
            if(r)  $display("PDMA_AXI_PIN R %0d %0d %0d",rid,rresp,rlast);
            if(b)  $display("PDMA_AXI_PIN B %0d %0d",bid,bresp);
            if(ar) $display("PDMA_AXI_PIN AR %0d",arid);
            if(aw) $display("PDMA_AXI_PIN AW %0d %0d %0d %0d %0d %0d",awid,atop,awlen,awsize,awburst,awaddr_low);
        end
    end
    final if(atomic_trace) $display("PDMA_AXI_PIN END");

    int unsigned fetch_outstanding, fetch_peak;
    initial if(enabled) forever begin
        @(posedge clk);
        if(!rst_n) begin
            read_ids.delete(); write_ids.delete(); unfinished_burst=0; partial_reads='0; fetch_outstanding=0;
        end else begin
            if(r) begin
                if(unfinished_burst && previous_rid!=rid) r_interleaves++;
                unfinished_burst=!rlast; previous_rid=rid;
                // Count IDs with a delivered nonterminal beat and no RLAST yet.
                partial_reads[rid]=!rlast;
                if($countones(partial_reads)>partial_read_peak) partial_read_peak=$countones(partial_reads);
                if(rlast) begin
                    r_overtakes+=retire(read_ids,rid);
                    if(rid==0) fetch_outstanding--;
                end
            end
            if(b) b_overtakes+=retire(write_ids,bid);
            if(ar) begin
                read_ids.push_back(arid);
                if(arid==0) fetch_outstanding++;
                if(fetch_outstanding>fetch_peak) fetch_peak=fetch_outstanding;
            end
            if(aw) begin
                write_ids.push_back(awid);
                if(atop[5]) read_ids.push_back(awid);
            end
            if(read_ids.size()>read_peak) read_peak=read_ids.size();
            if(write_ids.size()>write_peak) write_peak=write_ids.size();
        end
    end
    final if(enabled) begin
        $display("PDMA_AXI_FETCH id=0 peak_AR=%0d",fetch_peak);
        $display("PDMA_AXI_ACTIVITY peak_AR=%0d peak_AW=%0d RLAST_overtakes=%0d B_overtakes=%0d interleaved_R_switches=%0d peak_partial_RIDs=%0d",
            read_peak,write_peak,r_overtakes,b_overtakes,r_interleaves,partial_read_peak);
    end
endmodule
