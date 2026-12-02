module pdma_clock_domain #(
    parameter string NAME="reg",
    parameter string PATH="uvm_test_top.env.clocks.driver"
) (
    input wire cold_reset_start,
    output wire clock,
    output bit reset_n,
    output wire rst_process
);
    import uvm_pkg::*;
    jvs_clk_group_if #(.name(NAME),.path(PATH)) group_if();
    assign clock=group_if.gen_clk_ifs[0].clock;
    assign rst_process=group_if.gen_clk_ifs[0].rst_process;
    // The platform asserts one cold reset across the DUT and its AXI peers.
    // Each clock group supplies its own release edge after its real reset pulse.
    initial forever begin
        @(posedge cold_reset_start);
        reset_n <= 0;
        @(negedge group_if.gen_clk_ifs[0].reset_n);
        @(posedge group_if.gen_clk_ifs[0].reset_n);
        reset_n <= 1;
    end
    initial begin
        uvm_config_db#(virtual jvs_gen_clk_if)::set(null,"uvm_test_top.env.clocks",NAME,group_if.gen_clk_ifs[0]);
    end
endmodule
