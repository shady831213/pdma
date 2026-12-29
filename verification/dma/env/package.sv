`include "uvm_macros.svh"
package pdma_env_pkg;
    timeunit 1ns; timeprecision 1ps;
    import uvm_pkg::*;
    import svt_uvm_pkg::*;
    import svt_mem_uvm_pkg::*;
    import svt_axi_uvm_pkg::*;
    import jvs_pkg::*;
    import pdma_contract_records::*;
    import pdma_uvm_regs::*;
    import pdma_rtl_CommandState::*;
    import pdma_vip_pkg::*;
    `include "env/clocks.svh"
    `include "env/coverage/execution_phases.svh"
    `include "env/software/device_driver.svh"
    `include "env/coverage/performance.svh"
    `include "env/coverage/scenario_coverage.svh"
    `include "env/device_env.svh"
    `include "env/environment.svh"
endpackage
