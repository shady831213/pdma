virtual class management_test extends uvm_test;
    virtual subsystem_bus bus;
    typedef logic [31:0] word_t;
    localparam word_t WINDOWS = 'h1000;
    localparam int CHANNELS = 2;
    localparam word_t READY = BOOT_STATE_READY << BOOT_STATE_LSB;
    localparam word_t FAILED = (BOOT_STATE_FAILED << BOOT_STATE_LSB) |
                               (BOOT_ERROR_WINDOWSETUP << BOOT_ERROR_LSB);

    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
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

    task power_on();
        bus.idle(bus.firmware);
        bus.idle(bus.admin);
        bus.idle(bus.pf);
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
