package subsystem_tests;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import jvs_pkg::*;
    import pdma_contract_records::*;
    import pdma_subsystem_ControlRegistersLayout::*;
    localparam int unsigned ADMIN='h1000_0000, MANAGEMENT='h1100_0000;
    localparam int unsigned HOST='h4000_0000, HOST_BYTES='h0010_0000;
    localparam int unsigned CONTROL='h2000;
    import pdma_subsystem_FirmwareRegistersLayout::*;
    import pdma_subsystem_ChannelWindowRegistersLayout::*;
    import pdma_subsystem_ChannelWindowBlockLayout::*;
    `include "management_test.svh"
    `include "permissions_test.svh"
    `include "hart_agent.svh"
    `include "firmware_test.svh"
    `include "boot_test.svh"
    `include "pf_control.svh"
    `include "control_test.svh"
endpackage

module subsystem_top;
    import uvm_pkg::*;
    import subsystem_tests::*;
    bit clk;
    always #5ns clk = ~clk;
    subsystem_bus bus(clk);
    pdma_subsystem_ManagedReference dut (
        .clk, .rst_n(bus.rst_n), .admin(bus.admin), .firmware(bus.firmware),
        .request_irq(bus.request_irq), .response_irq(bus.response_irq), .event_irq(bus.event_irq),
        .control_enabled(bus.control_enabled), .address_space(bus.address_space), .pasid(bus.pasid),
        .pf(bus.pf), .memory(bus.memory), .gate(bus.gate), .opened(bus.opened),
        .owner(bus.owner), .irq(bus.irq), .fatal(bus.fatal), .fatal_irq(bus.fatal_irq)
    );
    initial begin
        uvm_config_db#(virtual subsystem_bus)::set(null, "uvm_test_top", "bus", bus);
        run_test();
    end
    // ISS wall time has no fixed relationship to simulation time. The
    // Rust runner supervises both peers even when the hart is in WFI.
    initial if ($test$plusargs("UVM_TESTNAME=permissions_test"))
        #100us $fatal(1, "Register simulation timed out");
endmodule
