virtual class management_test extends uvm_test;
    virtual subsystem_bus bus;
    subsystem_platform platform;
    pdma_clocks clocks;
    typedef logic [31:0] word_t;
    localparam word_t WINDOWS = 'h1000;
    localparam int CHANNELS = `PDMA_CHANNEL_COUNT;
    localparam word_t READY = BOOT_STATE_READY << BOOT_STATE_LSB;
    localparam word_t FAILED = (BOOT_STATE_FAILED << BOOT_STATE_LSB) |
                               (BOOT_ERROR_WINDOWSETUP << BOOT_ERROR_LSB);

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    // A scenario can select defaults before explicit run options apply.
    virtual function void configure(subsystem_configuration cfg);
    endfunction

    function void build_phase(uvm_phase phase);
        subsystem_configuration cfg=new;
        pdma_clocks_config cfg_clocks=new;
        string mode="fixed";
        super.build_phase(phase);
        void'($value$plusargs("clock_mode=%s",mode));
        if (mode=="tied") begin
            cfg_clocks.period_ns='{default:10};
            cfg_clocks.initial_phase='{default:128};
        end else cfg_clocks.select_mode(mode);
        `uvm_info("CLOCKS",$sformatf("mode=%s periods=%p jitter=%p phase=%p reset=%p",mode,
            cfg_clocks.period_ns,cfg_clocks.jitter,cfg_clocks.initial_phase,cfg_clocks.reset_cycles),UVM_LOW)
        uvm_config_db#(pdma_clocks_config)::set(this,"clocks","cfg",cfg_clocks);
        clocks=pdma_clocks::type_id::create("clocks",this);
        configure(cfg);
        cfg.apply_options();
        platform=subsystem_platform::type_id::create("platform",this);
        platform.cfg=cfg;
        if (!uvm_config_db#(virtual subsystem_bus)::get(this, "", "bus", bus))
            `uvm_fatal("BOOT", "Missing bus")
    endfunction

    function word_t window(int index);
        return WINDOWS + windows_offset(CHANNELS) + index * windows_stride(CHANNELS);
    endfunction

    function word_t channel_reset_offset(int channel);
        return pdma_rtl_DmaRegistersLayout::admin_offset(CHANNELS)
             + pdma_rtl_DmaAdminLayout::channels_offset(CHANNELS)
             + channel*pdma_rtl_DmaAdminLayout::channels_stride(CHANNELS)
             + pdma_rtl_ChannelAdminLayout::RESET_OFFSET;
    endfunction

    task reset_phase(uvm_phase phase);
        phase.raise_objection(this);
        initialize_ports();
        phase.drop_objection(this);
    endtask

    local task initialize_ports();
        bus.idle(bus.firmware);
        bus.idle(bus.admin);
        bus.idle(bus.pf);
        if((|bus.draining) && bus.quiesce_ack!==1)
            `uvm_fatal("QUIESCE","Physical reset before old owners drained")
        bus.draining='0;
        foreach(bus.expected_function[ch]) bus.expected_function[ch]=0;
        bus.bindings.delete();
        bus.quiesce_req = 0;
    endtask

    task power_on();
        initialize_ports();
        clocks.reset_all();
    endtask

    // The platform owns this pin. No hart transaction is required to make progress.
    task await_quiescence();
        repeat (2048) begin
            @(posedge bus.core_clk);
            if (bus.quiesce_ack===1) begin
                @(negedge bus.core_clk);
                return;
            end
        end
        `uvm_fatal("QUIESCE","Outstanding traffic did not drain")
    endtask

    task expect_boot(word_t value);
        word_t data;
        bus.transfer(bus.pf, 0, BOOT_OFFSET, 0, data);
        if (value !== data) `uvm_fatal("BOOT", $sformatf("observed %h expected %h", data, value))
    endtask

    task expect_work_denied(int ch, function_env requester=null);
        uvm_status_e status;
        uvm_reg_data_t data;
        uvm_reg rg;
        if(requester==null) requester=platform.pf;
        rg=requester.registers.channels_block[ch].control_block.irq_block.mask_reg;
        rg.write(status,1,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("WORK","Write to unauthorized channel")
        rg.read(status,data,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("WORK","Read from unauthorized channel")
        requester.registers.channels_block[ch].control_block.work_sync_reg.read(status,data,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("WORK","Synchronization bypassed window permissions")
    endtask

    task check_permissions();
        word_t data;
        if ({bus.gate, bus.opened, bus.owner[0], bus.owner[1], bus.control_enabled, bus.pasid, bus.address_space} !== '0)
            `uvm_fatal("RESET", "Permission state survived reset")
        expect_boot(BOOT_RESET);
        bus.transfer(bus.pf, 1, BOOT_OFFSET, READY, data, 1);
        bus.transfer(bus.pf, 0, WORK_WRITE_ENABLE_OFFSET, 0, data, 1);
        bus.transfer(bus.pf, 1, WORK_WRITE_ENABLE_OFFSET, 1, data, 1);
        bus.transfer(bus.pf, 1, window(0) + CONTROL_OPEN_OFFSET, 1, data, 1);
        bus.transfer(bus.firmware, 1, WORK_WRITE_ENABLE_OFFSET, 2, data, 1);
        bus.transfer(bus.firmware, 1, window(CHANNELS), 1, data, 1);
        expect_boot(BOOT_RESET);
        if ({bus.gate, bus.opened} !== '0) `uvm_fatal("ACL", "Denied write took effect")
    endtask
endclass
