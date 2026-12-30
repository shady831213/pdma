// Platform model for two AXI-Lite requesters sharing one Work aperture.
// Allow one read and one write concurrently. Round robin chooses only on
// idle lanes. The first AW or W offer binds both halves until B returns.
module work_fabric(input wire clk, rst_n, interface pf, vf, work,
        output wire [31:0] ar_function, aw_function,
        output bit read_contention, write_contention, output bit [1:0] crossed);
    bit reading, writing, read_vf, write_vf;
    bit sent_ar, sent_aw, sent_w;
    wire [1:0] reads={vf.arvalid,pf.arvalid};
    wire [1:0] writes={vf.awvalid || vf.wvalid,pf.awvalid || pf.wvalid};
    assign ar_function=read_vf;
    assign aw_function=write_vf;

    always_ff @(posedge clk) begin
        if(!rst_n) begin
            reading<=0; read_vf<=0; sent_ar<=0;
            writing<=0; write_vf<=0; sent_aw<=0; sent_w<=0;
        end else begin
            if(!reading && |reads) begin
                read_vf<=reads[1] && (!reads[0] || !read_vf);
                reading<=1;
            end
            if(work.arvalid && work.arready) sent_ar<=1;
            if(work.rvalid && work.rready) begin
                reading<=0;
                sent_ar<=0;
            end
            if(!writing && |writes) begin
                write_vf<=writes[1] && (!writes[0] || !write_vf);
                writing<=1;
            end
            if(work.awvalid && work.awready) sent_aw<=1;
            if(work.wvalid && work.wready) sent_w<=1;
            if(work.bvalid && work.bready) begin
                writing<=0;
                sent_aw<=0;
                sent_w<=0;
            end
        end
    end

    wire ar=reading && !sent_ar;
    wire aw=writing && !sent_aw;
    wire w=writing && !sent_w;
    assign work.arvalid=ar && reads[read_vf];
    assign work.arid='0;
    assign work.araddr=read_vf ? vf.araddr : pf.araddr;
    assign work.arprot=read_vf ? vf.arprot : pf.arprot;
    assign pf.arready=ar && !read_vf && work.arready;
    assign vf.arready=ar &&  read_vf && work.arready;
    assign work.rready=reading && (read_vf ? vf.rready : pf.rready);
    assign pf.rvalid=reading && !read_vf && work.rvalid;
    assign vf.rvalid=reading &&  read_vf && work.rvalid;
    assign pf.rid=work.rid;
    assign vf.rid=work.rid;
    assign pf.rdata=work.rdata;
    assign vf.rdata=work.rdata;
    assign pf.rresp=work.rresp;
    assign vf.rresp=work.rresp;

    assign work.awvalid=aw && (write_vf ? vf.awvalid : pf.awvalid);
    assign work.awid='0;
    assign work.awaddr=write_vf ? vf.awaddr : pf.awaddr;
    assign work.awprot=write_vf ? vf.awprot : pf.awprot;
    assign pf.awready=aw && !write_vf && work.awready;
    assign vf.awready=aw &&  write_vf && work.awready;
    assign work.wvalid=w && (write_vf ? vf.wvalid : pf.wvalid);
    assign work.wdata=write_vf ? vf.wdata : pf.wdata;
    assign work.wstrb=write_vf ? vf.wstrb : pf.wstrb;
    assign pf.wready=w && !write_vf && work.wready;
    assign vf.wready=w &&  write_vf && work.wready;
    assign work.bready=writing && (write_vf ? vf.bready : pf.bready);
    assign pf.bvalid=writing && !write_vf && work.bvalid;
    assign vf.bvalid=writing &&  write_vf && work.bvalid;
    assign pf.bid=work.bid;
    assign vf.bid=work.bid;
    assign pf.bresp=work.bresp;
    assign vf.bresp=work.bresp;

    // Check the shared side too. The two VIP monitors only see their own replies.
    assert property (@(posedge clk) disable iff(!rst_n) work.rvalid |-> sent_ar)
        else $fatal(1,"Work R without AR");
    assert property (@(posedge clk) disable iff(!rst_n) work.bvalid |-> sent_aw && sent_w)
        else $fatal(1,"Work B without AW and W");
    always_ff @(posedge clk) begin
        if(!rst_n) begin
            read_contention<=0; write_contention<=0; crossed<='0;
        end else begin
            if(reading && reads[!read_vf]) read_contention<=1;
            if(writing && writes[!write_vf]) write_contention<=1;
            if(reading && writing && read_vf!=write_vf) crossed[read_vf]<=1;
        end
    end
endmodule
