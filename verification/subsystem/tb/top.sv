`include "subsystem_binding.svh"
module subsystem_top;
    import uvm_pkg::*;
    import subsystem_env_pkg::*;
    import subsystem_tests::*;
    import svt_axi_uvm_pkg::*;
    wire work_clk, admin_clk, core_clk, bus_clk;
    wire work_rst_n, admin_rst_n, core_rst_n, bus_rst_n;
    wire [3:0] resetting;
    wire cold_reset_start=|resetting;
    pdma_clock_domain #(.NAME("reg"),.ENV_PATH("uvm_test_top.clocks")) work_domain(
        .cold_reset_start,.clock(work_clk),.reset_n(work_rst_n),.rst_process(resetting[0]));
    pdma_clock_domain #(.NAME("core"),.ENV_PATH("uvm_test_top.clocks")) core_domain(
        .cold_reset_start,.clock(core_clk),.reset_n(core_rst_n),.rst_process(resetting[1]));
    pdma_clock_domain #(.NAME("bus"),.ENV_PATH("uvm_test_top.clocks")) bus_domain(
        .cold_reset_start,.clock(bus_clk),.reset_n(bus_rst_n),.rst_process(resetting[2]));
    pdma_clock_domain #(.NAME("admin"),.ENV_PATH("uvm_test_top.clocks")) admin_domain(
        .cold_reset_start,.clock(admin_clk),.reset_n(admin_rst_n),.rst_process(resetting[3]));
    subsystem_bus bus(.*);
    `include "env/mailbox/service.svh"
    svt_axi_if pf_bus(), vf_bus(), memory_bus();
    `PDMA_REGISTER_INTERFACE pf_work(), vf_work();
    assign pf_bus.common_aclk=work_clk;
    assign vf_bus.common_aclk=work_clk;
    assign pf_bus.master_if[0].aresetn=work_rst_n;
    assign vf_bus.master_if[0].aresetn=work_rst_n;
    assign memory_bus.common_aclk=bus_clk;
    assign memory_bus.slave_if[0].aresetn=bus_rst_n;
    subsystem_work_master host(pf_bus,pf_work,work_clk,work_rst_n);
    subsystem_work_master guest(vf_bus,vf_work,work_clk,work_rst_n);
    work_fabric fabric(.clk(work_clk), .rst_n(work_rst_n), .pf(pf_work), .vf(vf_work), .work(bus.work),
        .ar_function(bus.work_ar_function), .aw_function(bus.work_aw_function),
        .read_contention(bus.work_read_contention), .write_contention(bus.work_write_contention),
        .crossed(bus.work_crossed));
    subsystem_memory target(memory_bus,bus.memory,bus.ar_space,bus.aw_space);
    for(genvar f=0;f<2;f++) begin : functions
        for(genvar ch=0;ch<`PDMA_CHANNEL_COUNT;ch++) begin : channel_irqs
            jvs_int_if #(1) pins();
            assign pins.clk=core_clk;
            assign pins.interrupt=bus.irq[f][ch];
            initial uvm_config_db#(virtual jvs_int_if #(1))::set(null,
                $sformatf("uvm_test_top.platform.%s.channel_%0d.irq.jvs_int_agent",f==0 ? "pf" : "vf",ch),
                "jvs_int_if",pins);
        end
    end
    pdma_subsystem_ManagedReference #(.CONTEXTS(`PDMA_CONTEXTS)) dut (
        .memory_ar_access(bus.ar_access), .memory_aw_access(bus.aw_access),
        .quiesce_req(bus.quiesce_req), .quiesce_ack(bus.quiesce_ack),
        .work_clk,.work_rst_n,.admin_clk,.admin_rst_n,.core_clk,.core_rst_n,.bus_clk,.bus_rst_n,
        .admin(bus.admin), .firmware(bus.firmware),
        .request_irq(bus.request_irq), .response_irq(bus.response_irq), .event_irq(bus.event_irq),
        .control_enabled(bus.control_enabled), .address_space(bus.address_space), .pasid(bus.pasid),
        .work_ar_function(bus.work_ar_function), .work_aw_function(bus.work_aw_function),
        .pf(bus.pf), .work_cfg(bus.work), .memory(bus.memory), .gate(bus.gate), .opened(bus.opened),
        .memory_ar_function(bus.memory_ar_function), .memory_aw_function(bus.memory_aw_function),
        .owner(bus.owner), .irq(bus.irq), .fatal(bus.fatal), .fatal_irq(bus.fatal_irq)
    );
    initial begin
        uvm_config_db#(virtual subsystem_bus)::set(null, "uvm_test_top", "bus", bus);
        uvm_config_db#(svt_axi_vif)::set(null,"uvm_test_top.platform.pf.work.bus","vif",pf_bus);
        uvm_config_db#(svt_axi_vif)::set(null,"uvm_test_top.platform.vf.work.bus","vif",vf_bus);
        uvm_config_db#(svt_axi_vif)::set(null,"uvm_test_top.platform.target","vif",memory_bus);
        run_test();
    end
    // ISS wall time has no fixed relationship to simulation time. The
    // Rust runner supervises both peers even when the hart is in WFI.
    initial if ($test$plusargs("UVM_TESTNAME=permissions_test"))
        #100us $fatal(1, "Register simulation timed out");
endmodule
