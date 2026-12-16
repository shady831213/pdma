// Attached only by scenarios which must synchronize with an operand read.
class pdma_read_witness extends svt_axi_port_monitor_callback;
    longint unsigned address;
    bit accepted, observed, match_byte;
    local function bit contains_address(svt_axi_transaction item);
        return item.addr==address || (match_byte && item.addr<address &&
            address-item.addr<item.burst_length*(1<<item.burst_size)-item.addr%(1<<item.burst_size));
    endfunction
    virtual function void read_address_phase_ended(svt_axi_port_monitor axi_monitor,svt_axi_transaction item);
        if(contains_address(item)) accepted=1;
    endfunction
    function new(); super.new("read_witness"); endfunction
    virtual function void read_data_phase_ended(svt_axi_port_monitor axi_monitor,svt_axi_transaction item);
        if(contains_address(item)) observed=1;
    endfunction
endclass
