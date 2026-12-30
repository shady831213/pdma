virtual class management_test extends uvm_test;
    virtual subsystem_bus bus;
    subsystem_platform platform;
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
        super.build_phase(phase);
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

    task reset_phase(uvm_phase phase);
        phase.raise_objection(this);
        power_on();
        phase.drop_objection(this);
    endtask

    // Switch the one Work master only after all accesses made under the
    // previous identity have finished, including interrupt service.
    function void select_work(int unsigned requester);
        bus.work_ar_function=requester;
        bus.work_aw_function=requester;
    endfunction

    task power_on();
        bus.idle(bus.firmware);
        bus.idle(bus.admin);
        bus.idle(bus.pf);
        select_work(0);
        bus.rst_n = 0;
        repeat (5) @(posedge bus.clk);
        bus.rst_n <= 1;
        repeat (5) @(posedge bus.clk);
    endtask

    task expect_boot(word_t value);
        word_t data;
        bus.transfer(bus.pf, 0, BOOT_OFFSET, 0, data);
        if (value !== data) `uvm_fatal("BOOT", $sformatf("observed %h expected %h", data, value))
    endtask

    task expect_work_denied(int ch);
        uvm_status_e status;
        uvm_reg_data_t data;
        uvm_reg rg=platform.registers.channels_block[ch].control_block.irq_block.mask_reg;
        rg.write(status,1,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("WORK","Write to unauthorized channel")
        rg.read(status,data,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("WORK","Read from unauthorized channel")
        platform.registers.channels_block[ch].control_block.work_sync_reg.read(status,data,UVM_FRONTDOOR);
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
