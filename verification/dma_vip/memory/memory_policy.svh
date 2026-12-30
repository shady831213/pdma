// Address-dependent memory policy follows actual VIP address observations. In
// particular a W-first notification has no usable AW address yet. The VIP owns
// transaction assembly, W readiness and the eventual backing-memory update.
class pdma_memory_policy extends svt_axi_port_monitor_callback;
    pdma_configuration behavior;
    pdma_memory memory;
    function new(string name="memory_policy"); super.new(name); endfunction
    // INCR uses an aligned transfer envelope. The first beat starts at
    // AxADDR. AW alone cannot describe the last active byte, especially
    // when the write data precedes the address.
    localparam int unsigned LANES=pdma_configuration::MEMORY_BEAT_BYTES;
    virtual function void write_resp_phase_started(svt_axi_port_monitor axi_monitor,svt_axi_transaction item);
        int unsigned unit=1<<item.burst_size;
        longint unsigned base=item.addr-item.addr%unit;
        int unsigned count=0;
        if(item.xact_type!=svt_axi_transaction::WRITE) return;
        if(item.wstrb.size()!=item.burst_length)
            `uvm_fatal("DMA_WRITE_LENGTH","Write response without all data beats")
        foreach(item.wstrb[i]) begin
            longint unsigned word=base+i*unit;
            bit active=0;
            for(int lane=0;lane<LANES;lane++) begin
                longint unsigned addr=word-word%LANES+lane;
                if(item.wstrb[i][lane]===1'b1) begin
                    if(addr!=item.addr+count || addr<word || addr-word>=unit)
                        `uvm_fatal("DMA_WRITE_STROBE","Strobe outside transfer or hole in contiguous write")
                    active=1;
                    count++;
                end else if(item.wstrb[i][lane]!==1'b0)
                    `uvm_fatal("DMA_WRITE_STROBE","Unknown byte enable")
            end
            if(!active) `uvm_fatal("DMA_WRITE_STROBE","Empty write beat")
        end
        memory.assert_access(item.addr,count,item.addr_user[31:0],1,item.addr_user[34:32]);
    endfunction
    function void apply_access(svt_axi_transaction item);
        bit writing=item.xact_type==svt_axi_transaction::WRITE;
        bit has_read_response=!writing;
        int unsigned unit=1<<item.burst_size;
        int unsigned size=item.burst_length*unit;
        bit inject;
`ifdef SVT_ACE5_ENABLE
        if(item.xact_type==svt_axi_transaction::ATOMIC) begin
            writing=1;
            if(item.atomic_transaction_type==svt_axi_transaction::COMPARE) size/=2;
        end
`endif
        // Compare has a pair of operands and one operand-sized memory effect.
        // All other non-atomic requests advance from the first aligned word.
        if(item.xact_type inside {svt_axi_transaction::WRITE,svt_axi_transaction::READ})
            size-=item.addr%unit;
        if(item.xact_type==svt_axi_transaction::WRITE) begin
            int unsigned required=size>unit ? size-unit+1 : 1;
            memory.assert_access(item.addr,required,item.addr_user[31:0],1,item.addr_user[34:32]);
        end else memory.assert_access(item.addr,size,item.addr_user[31:0],writing,item.addr_user[34:32]);
        if(memory.denied(item.addr)) begin
            if(writing) begin
                item.bresp=svt_axi_transaction::DECERR;
                item.resp_user=0;
            end
            if(has_read_response) foreach(item.rresp[i]) begin
                item.rresp[i]=svt_axi_transaction::DECERR;
                item.data_user[i]=0;
            end
            return;
        end
        inject=behavior.fault_enabled[writing] && (item.addr==behavior.fault_address[writing] ||
            (behavior.match_fault_byte[writing] && behavior.fault_address[writing]>=item.addr &&
             behavior.fault_address[writing]-item.addr<size));
        if(inject) behavior.injected++;
        if(inject && writing && item.data_status==svt_sequence_item::ACCEPT) behavior.w_first_faults++;
        if(writing) begin
            item.bresp=!inject || behavior.inject_okay[1] ? svt_axi_transaction::OKAY :
                behavior.decode_error ? svt_axi_transaction::DECERR : svt_axi_transaction::SLVERR;
            item.resp_user=inject ? behavior.fault_reason[writing] : 0;
`ifdef SVT_ACE5_ENABLE
            if(item.xact_type==svt_axi_transaction::ATOMIC) begin
                foreach(item.atomic_read_data_user[i]) item.atomic_read_data_user[i]=
                    inject && behavior.atomic_read_reason>=0 ? behavior.atomic_read_reason : item.resp_user;
            end
`endif
        end else begin
            if(inject && behavior.read_beat_reasons.size()>item.burst_length)
                `uvm_fatal("INJECTION_LENGTH","Read burst is shorter than the requested response sequence")
            foreach(item.data_user[i]) item.data_user[i]=!inject ? 0 :
                i<behavior.read_beat_reasons.size() ? behavior.read_beat_reasons[i] : behavior.fault_reason[writing];
        end
        // The VIP provides R beats for reads and for atomics that return data.
        if(has_read_response) foreach(item.rresp[i]) item.rresp[i]=!inject || behavior.inject_okay[0] ? svt_axi_transaction::OKAY :
            behavior.decode_error ? svt_axi_transaction::DECERR : svt_axi_transaction::SLVERR;
    endfunction
    virtual function void write_address_phase_ended(svt_axi_port_monitor axi_monitor,svt_axi_transaction item);
        apply_access(item);
    endfunction
endclass
