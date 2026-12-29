`timescale 1ns/1ps
module pdma_vip_top;
    import uvm_pkg::*;
    import svt_axi_uvm_pkg::*;
    import pdma_vip_pkg::*;
    import pdma_env_pkg::*;
    import pdma_tests_pkg::*;
    wire reg_clk,core_clk,bus_clk;
`ifdef PDMA_SPLIT_CFG
    wire admin_clk;
    wire [3:0] reset_activity;
`else
    wire [2:0] reset_activity;
`endif
    wire cold_reset_start=|reset_activity;
    pdma_control_if control(reg_clk,core_clk,bus_clk
`ifdef PDMA_SPLIT_CFG
        ,admin_clk
`endif
    );
    pdma_clock_domain #(.NAME("reg")) reg_domain(.cold_reset_start,
        .clock(reg_clk),.reset_n(control.reg_rst_n),.rst_process(reset_activity[0]));
    pdma_clock_domain #(.NAME("core")) core_domain(.cold_reset_start,
        .clock(core_clk),.reset_n(control.core_rst_n),.rst_process(reset_activity[1]));
    pdma_clock_domain #(.NAME("bus")) bus_domain(.cold_reset_start,
        .clock(bus_clk),.reset_n(control.bus_rst_n),.rst_process(reset_activity[2]));
    svt_axi_if host_bus(), memory_bus();
    assign host_bus.common_aclk=reg_clk;
    assign memory_bus.common_aclk=bus_clk;
    assign host_bus.master_if[0].aresetn=control.reg_rst_n;
    assign memory_bus.slave_if[0].aresetn=control.bus_rst_n;
`ifdef PDMA_SPLIT_CFG
    svt_axi_if admin_bus();
    pdma_clock_domain #(.NAME("admin")) admin_domain(.cold_reset_start,
        .clock(admin_clk),.reset_n(control.admin_rst_n),.rst_process(reset_activity[3]));
    assign admin_bus.common_aclk=admin_clk;
    assign admin_bus.master_if[0].aresetn=control.admin_rst_n;
    initial uvm_config_db#(svt_axi_vif)::set(null,"uvm_test_top.env.admin_port.bus","vif",admin_bus);
    pdma_vip_dut dut(host_bus,admin_bus,memory_bus,control);
`else
    pdma_vip_dut dut(host_bus,memory_bus,control);
`endif
    for(genvar ch=0;ch<`PDMA_CHANNEL_COUNT;ch++) begin : channel_irqs
        jvs_int_if #(1) pins();
        assign pins.clk=core_clk;
        assign pins.interrupt=control.irq[ch];
        initial uvm_config_db#(virtual jvs_int_if #(1))::set(null,
            $sformatf("uvm_test_top.env.device.channel_%0d.irq.jvs_int_agent",ch),"jvs_int_if",pins);
    end
    jvs_int_if #(1) fatal_irq();
    assign fatal_irq.clk=core_clk;
    assign fatal_irq.interrupt=control.fatal_irq;
    initial begin
        uvm_config_db#(virtual jvs_int_if #(1))::set(null,"uvm_test_top.env.device.fatal_irq.jvs_int_agent","jvs_int_if",fatal_irq);
        uvm_config_db#(svt_axi_vif)::set(null,"uvm_test_top.env.work_port.bus","vif",host_bus);
        uvm_config_db#(svt_axi_vif)::set(null,"uvm_test_top.env.memory_bus","vif",memory_bus);
        uvm_config_db#(virtual pdma_control_if)::set(null,"uvm_test_top.env","control",control);
        run_test();
    end
    initial begin #20000000; $fatal(1,"PDMA_VIP_WATCHDOG"); end
endmodule
