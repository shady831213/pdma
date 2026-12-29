package subsystem_tests;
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
    import subsystem_env_pkg::*;
    `include "tests/base/management_test.svh"
    `include "tests/base/firmware_test.svh"
    `include "tests/boot/boot_test.svh"
    `include "tests/control/permissions_test.svh"
    `include "tests/control/control_test.svh"
    `include "tests/control/lifecycle_test.svh"
    `include "tests/mailbox/mailbox_test.svh"
    `include "tests/dma/dma_test.svh"
endpackage
