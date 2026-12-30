// Independent AXI4 pin accounting. An empty bus is insufficient if a slave
// owes a response. WLAST may precede AW and is counted independently.
int unsigned ar_outstanding, aw_outstanding, w_outstanding;
always @(posedge clk) begin
    if(!rst_n) begin
        ar_outstanding<=0;
        aw_outstanding<=0;
        w_outstanding<=0;
    end else begin
        ar_outstanding<=ar_outstanding+(memory.arvalid && memory.arready)
                                      -(memory.rvalid && memory.rready && memory.rlast);
        aw_outstanding<=aw_outstanding+(memory.awvalid && memory.awready)
                                      -(memory.bvalid && memory.bready);
        w_outstanding<=w_outstanding+(memory.wvalid && memory.wready && memory.wlast)
                                    -(memory.bvalid && memory.bready);
        if (quiesce_ack && (ar_outstanding || aw_outstanding || w_outstanding))
            $fatal(1,"Quiesce with outstanding AR=%0d AW=%0d W=%0d",
                ar_outstanding,aw_outstanding,w_outstanding);
    end
end

// Acknowledgement covers both the register apertures and all memory
// traffic. Responses already accepted by the master have no live debt.
assert property (@(posedge clk) disable iff (!rst_n)
    quiesce_ack |=> quiesce_ack)
    else $fatal(1,"Quiescence dropped before physical reset");
assert property (@(posedge clk) disable iff (!rst_n)
    quiesce_ack |-> !{memory.arvalid,memory.awvalid,memory.wvalid,memory.rvalid,memory.bvalid,
                       work.arready,work.awready,work.wready,work.rvalid,work.bvalid,
                       admin.arready,admin.awready,admin.wready,admin.rvalid,admin.bvalid,
                       firmware.arready,firmware.awready,firmware.wready,firmware.rvalid,firmware.bvalid,
                       pf.arready,pf.awready,pf.wready,pf.rvalid,pf.bvalid})
    else $fatal(1,"Register or memory port active after acknowledgement");
