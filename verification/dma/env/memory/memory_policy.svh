// Address-dependent memory policy follows actual VIP address observations. In
// particular a W-first notification has no usable AW address yet. The VIP owns
// transaction assembly, W readiness and the eventual backing-memory update.
class pdma_memory_policy extends svt_axi_port_monitor_callback;
    pdma_configuration behavior;
    pdma_memory memory;
    function new(string name="memory_policy"); super.new(name); endfunction
    function void apply_access(svt_axi_transaction item);
        bit writing=item.xact_type==svt_axi_transaction::WRITE;
        bit has_read_response=!writing;
        int unsigned size=item.burst_length*(1<<item.burst_size);
        bit inject;
`ifdef SVT_ACE5_ENABLE
        if(item.xact_type==svt_axi_transaction::ATOMIC) begin
            writing=1;
            if(item.atomic_transaction_type==svt_axi_transaction::COMPARE) size/=2;
        end
`endif
        memory.assert_access(item.addr,size,item.addr_user[31:0],writing,item.addr_user[34:32]);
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
