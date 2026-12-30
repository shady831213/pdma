// Drive the privileged port directly to cover states the boot ELF never enters.
class permissions_test extends management_test;
    `uvm_component_utils(permissions_test)
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction

    local task check_discovery();
        uvm_status_e status;
        uvm_reg_data_t count;
        platform.pf.registers.discovery_block.channel_num_reg.read(status,count,UVM_FRONTDOOR);
        if (status!==UVM_IS_OK || count!==CHANNELS)
            `uvm_fatal("DISCOVERY","Work discovery must be readable before the first grant")
    endtask

    local task control_access();
        word_t data;
        bus.transfer(bus.pf,0,CONTEXT_TABLE,0,data,1);
        bus.transfer(bus.pf,1,CONTEXT_TABLE+pdma_subsystem_ContextManagementRegistersLayout::REQUEST_OFFSET,1,data,1);
        bus.transfer(bus.firmware,0,CONTEXT_TABLE,0,data);
        if(data!==`PDMA_CONTEXTS) `uvm_fatal("PERMISSION","Unexpected context table capacity")
        bus.transfer(bus.pf,1,CONTROL+NOTIFICATION_RESPONSE_OFFSET,1,data,1);
        bus.transfer(bus.firmware,1,CONTROL+REQUEST_OFFSET,1,data,1);
        bus.transfer(bus.pf,0,CONTROL+REQUEST_OFFSET,0,data,1);
        bus.transfer(bus.firmware,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET,1,data,1);
        bus.transfer(bus.pf,1,CONTROL+NOTIFICATION_EVENT_ERROR_OFFSET,1,data,1);
        bus.transfer(bus.firmware,1,CONTROL+NOTIFICATION_EVENT_ERROR_OFFSET,1,data);
        bus.transfer(bus.pf,0,CONTROL+NOTIFICATION_EVENT_ERROR_OFFSET,0,data);
        if(data!==1) `uvm_fatal("EVENT","Event error was not retained")
        // A partial bootstrap remains unpublished until a valid enable.
        bus.transfer(bus.pf,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET,'h1200,data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET+4,1,data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ATTRIBUTES_PASID_OFFSET,1,data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ENABLE_OFFSET,1,data,1);
        if(bus.control_enabled!==0) `uvm_fatal("CONFIG","Published an invalid Default PASID")
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ATTRIBUTES_ADDRESS_SPACE_OFFSET,1,data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ENABLE_OFFSET,1,data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ENABLE_OFFSET,0,data,1);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET+4,0,data,1);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ATTRIBUTES_PASID_OFFSET,0,data,1);
        bus.transfer(bus.firmware,0,CONTROL+CONFIG_BOOTSTRAP_OFFSET+4,0,data);
        if(data!==1 || bus.control_enabled!==1 || bus.address_space!==1 || bus.pasid!==1)
            `uvm_fatal("CONFIG","Frozen configuration changed")
        bus.transfer(bus.firmware,0,CONTROL+CONFIG_BOOTSTRAP_OFFSET,0,data);
        if(data!=='h1200) `uvm_fatal("CONFIG","Low bootstrap word changed")
    endtask

    task main_phase(uvm_phase phase);
        word_t data;
        word_t channel_mask = pdma_rtl_DmaRegistersLayout::channels_offset(CHANNELS) +
                              pdma_rtl_ChannelBlockLayout::CONTROL_IRQ_MASK_OFFSET;
        word_t dma_reset = pdma_rtl_DmaRegistersLayout::admin_offset(CHANNELS) +
                           pdma_rtl_DmaAdminLayout::control_offset(CHANNELS) +
                           pdma_rtl_DmaControlLayout::RESET_OFFSET;
        phase.raise_objection(this);
        check_permissions();
        check_discovery();
        control_access();

        bus.transfer(bus.firmware, 1, BOOT_OFFSET, FAILED, data);
        bus.transfer(bus.firmware, 1, BOOT_OFFSET, ~BOOT_WRITABLE, data, 1);
        expect_boot(FAILED);

        // A privileged read is always legal. Only the gate enables work writes.
        bus.transfer(bus.admin, 1, channel_mask, 1, data, 1);
        bus.transfer(bus.admin, 0, channel_mask, 0, data);
        if (data !== 0) `uvm_fatal("ADMIN", "Rejected write affected Work")
        bus.transfer(bus.firmware, 1, WORK_WRITE_ENABLE_OFFSET, 1, data);
        bus.transfer(bus.admin, 1, channel_mask, 1, data);
        bus.transfer(bus.admin, 0, channel_mask, 0, data);
        if (data !== 1) `uvm_fatal("ADMIN", "Enabled write failed")

        // DMA reset must leave the management session intact.
        bus.transfer(bus.admin, 1, dma_reset, 1, data);
        do bus.transfer(bus.admin, 0, dma_reset, 0, data); while (data != 0);
        bus.transfer(bus.admin, 0, channel_mask, 0, data);
        if (data !== 0 || bus.gate !== 1 || bus.control_enabled !== 1) `uvm_fatal("RESET", "DMA reset scope mismatch")
        expect_boot(FAILED);

        // The PF sees its own readiness. Rebinding a live channel must fail.
        bus.transfer(bus.firmware, 1, window(1) + CONTROL_OPEN_OFFSET, 1, data);
        bus.transfer(bus.firmware, 1, window(1) + CONTROL_OWNER_OFFSET, 7, data, 1);
        bus.transfer(bus.pf, 0, window(1) + STATUS_READY_OFFSET, 0, data);
        if (data !== 1 || bus.opened !== 2'b10 || bus.owner[1] !== 0)
            `uvm_fatal("ACL", "Live window ownership changed")
        bus.transfer(bus.firmware, 1, window(1) + CONTROL_OPEN_OFFSET, 0, data);
        bus.transfer(bus.firmware, 1, window(1) + CONTROL_OWNER_OFFSET, 7, data);
        bus.transfer(bus.firmware, 1, window(1) + CONTROL_OPEN_OFFSET, 1, data);
        bus.transfer(bus.pf, 0, window(1) + STATUS_READY_OFFSET, 0, data, 1);
        if (data !== 0 || bus.owner[1] !== 7) `uvm_fatal("ACL", "Foreign readiness leaked")

        // A live foreign window cannot be read or modified via PF Work.
        // The privileged port can still inspect the same channel.
        expect_work_denied(1);
        bus.transfer(bus.admin,0,channel_mask+pdma_rtl_DmaRegistersLayout::channels_stride(CHANNELS),0,data);
        if (data !== 0) `uvm_fatal("ACL","Denied PF write reached foreign channel")

        // All responses have returned. This checks cold reset, not live drain.
        power_on();
        check_permissions();
        $display("PDMA_PERMISSIONS_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
