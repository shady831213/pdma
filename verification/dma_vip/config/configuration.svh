class pdma_configuration extends uvm_object;
    // The immutable DUT profile configures the VIP and generated register model.
    localparam int unsigned REGISTER_DATA_BITS=`PDMA_REGISTER_BITS, MEMORY_DATA_BITS=`PDMA_MEMORY_BITS;
    localparam int unsigned REGISTER_WORD_BYTES=REGISTER_DATA_BITS/8;
    localparam int unsigned MEMORY_BEAT_BYTES=MEMORY_DATA_BITS/8, AXI_BOUNDARY_BYTES=4096;
    localparam int unsigned COPY_BURST_BEATS=`PDMA_BURST_BEATS;
    localparam int unsigned COPY_BURST_BYTES=MEMORY_BEAT_BYTES*COPY_BURST_BEATS;
    int channel_count=`PDMA_CHANNEL_COUNT;
    int unsigned command_capacity=4, event_capacity=2;
    bit[64:0] command_ring_address=`JVS_MEM_NULL;
    bit[64:0] event_ring_address[int unsigned];
    longint unsigned heap_base='h10000, heap_size='h100000;
    int unsigned poll_limit=4000, irq_timeout_ns;
    time fence_poll_interval=100ns;
    bit[31:0] ring_context=0;
    int delay_max=7;
    int write_address_delay=-1, write_data_ready_delay=-1;
    bit memory_default_ready, register_default_ready;
    int memory_outstanding=1, register_outstanding=1;
    bit [1:0] fault_enabled; // Independent read and write response injection.
    bit [1:0] match_fault_byte; // Match any transfer containing the selected byte.
    bit [1:0] fault_reason[2];
    bit [1:0] inject_okay; // Select OKAY independently for R (0) and B (1) on an injected access.
    int atomic_read_reason=-1; // Default: atomic R reports the same reason as B.
    bit decode_error; // Select DECERR instead of SLVERR for injected failures.
    bit [1:0] read_beat_reasons[$];
    bit [63:0] fault_address[2];
    int injected=0;
    int w_first_faults=0;
    longint unsigned hold_read_begin, hold_read_end; // Half-open address range for suspended reads.
    bit hold_write;
    svt_axi_transaction held[$];
    function new(string name="configuration");
        super.new(name);
    endfunction
    function svt_axi_system_configuration system_config(bit software_port);
        svt_axi_system_configuration c=new;
        svt_axi_port_configuration p;
        c.num_masters=software_port ? 1 : 0;
        c.num_slaves=software_port ? 0 : 1;
        c.create_sub_cfgs(c.num_masters,c.num_slaves);
        p=software_port ? c.master_cfg[0] : c.slave_cfg[0];
        p.is_active=1;
        p.axi_interface_type=software_port ? svt_axi_port_configuration::AXI4_LITE : svt_axi_port_configuration::AXI4;
        p.addr_width=software_port ? 32 : 64;
        p.data_width=software_port ? REGISTER_DATA_BITS : MEMORY_DATA_BITS;
        p.id_width=software_port ? 1 : `PDMA_ID_BITS;
        p.wysiwyg_enable=1;
        p.num_outstanding_xact=software_port ? register_outstanding : memory_outstanding;
        p.transaction_coverage_enable=1;
        p.per_clock_cycle_signal_checks_enable=1;
        if(software_port) begin
            p.default_bready=register_default_ready; p.default_rready=register_default_ready;
        end else begin
`ifdef SVT_ACE5_ENABLE
            p.ace_version=svt_axi_port_configuration::ACE_VERSION_2_0;
            p.atomic_transactions_enable=1;
`endif
            p.addr_user_width=35; p.data_user_width=2; p.resp_user_width=2;
            p.awuser_enable=1; p.aruser_enable=1; p.ruser_enable=1; p.buser_enable=1;
            p.default_awready=memory_default_ready;
            p.default_arready=memory_default_ready; p.default_wready=memory_default_ready;
            p.read_data_reordering_depth=memory_outstanding<`SVT_AXI_MAX_READ_DATA_REORDERING_DEPTH
                ? memory_outstanding : `SVT_AXI_MAX_READ_DATA_REORDERING_DEPTH;
            p.write_resp_reordering_depth=memory_outstanding<`SVT_AXI_MAX_WRITE_RESP_REORDERING_DEPTH
                ? memory_outstanding : `SVT_AXI_MAX_WRITE_RESP_REORDERING_DEPTH;
            p.reordering_algorithm=svt_axi_port_configuration::RANDOM;
            p.read_interleaving_disabled=0;
            // The same-ID depth coverpoint monitors one physical ID. Channel 0
            // uses ID 1 for execution reads and writes and ID 0 for Fetch.
            p.cov_same_id_in_outstanding_xacts=1;
            c.set_addr_range(0,0,64'hffff_ffff_ffff_ffff);
        end
        return c;
    endfunction
endclass
