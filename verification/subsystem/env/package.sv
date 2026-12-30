package subsystem_env_pkg;
    timeunit 1ns; timeprecision 1ps;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import jvs_pkg::*;
    import svt_uvm_pkg::*;
    import svt_axi_uvm_pkg::*;
    import svt_mem_uvm_pkg::*;
    import pdma_vip_pkg::*;
    import pdma_uvm_regs::*;
    import pdma_contract_records::*;
    import pdma_subsystem_ControlRegistersLayout::*;
    import pdma_subsystem_FirmwareRegistersLayout::*;
    import pdma_subsystem_ChannelWindowRegistersLayout::*;
    import pdma_subsystem_ChannelWindowBlockLayout::*;
    localparam int unsigned ADMIN='h1000_0000, MANAGEMENT='h1100_0000;
    localparam int unsigned CONTROL='h2000, CONTEXT_TABLE='h3000;
    `include "env/configuration.svh"
    `include "env/memory/shared_memory.svh"
    `include "env/memory/function_memory.svh"
    `include "env/function_env.svh"
    `include "env/cpu/hart_agent.svh"
    `include "env/software/pf_control.svh"
    `include "env/environment.svh"
endpackage
