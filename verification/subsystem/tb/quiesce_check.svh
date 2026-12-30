// Independent AXI4 pin accounting. An empty bus is insufficient if a slave
// owes a response. WLAST may precede AW and is counted independently.
int unsigned ar_outstanding, aw_outstanding, w_outstanding;
always @(posedge bus_clk) begin
    if(!bus_rst_n) begin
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

// Sample each interface on its own clock, including after acknowledgement.
assert property (@(posedge core_clk) disable iff (!core_rst_n)
    quiesce_ack |=> quiesce_ack)
    else $fatal(1,"Quiescence dropped before physical reset");
assert property (@(posedge bus_clk) disable iff (!bus_rst_n)
    quiesce_ack |-> !{memory.arvalid,memory.awvalid,memory.wvalid,memory.rvalid,memory.bvalid})
    else $fatal(1,"Memory port active after acknowledgement");
assert property (@(posedge work_clk) disable iff (!work_rst_n)
    quiesce_ack |-> !{work.arready,work.awready,work.wready,work.rvalid,work.bvalid,
                       pf.arready,pf.awready,pf.wready,pf.rvalid,pf.bvalid,response_irq,event_irq})
    else $fatal(1,"Work or PF port active after acknowledgement");
assert property (@(posedge admin_clk) disable iff (!admin_rst_n)
    quiesce_ack |-> !{admin.arready,admin.awready,admin.wready,admin.rvalid,admin.bvalid,
                       firmware.arready,firmware.awready,firmware.wready,firmware.rvalid,firmware.bvalid,request_irq})
    else $fatal(1,"Admin or firmware port active after acknowledgement");
