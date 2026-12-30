// PF software uses the control ring. The independent hart observer checks
// the order of completed MMIO accesses, including the selected reset bank.
class lifecycle_test extends drain_session;
    `uvm_component_utils(lifecycle_test)
    localparam int CH=1;
    function new(string name,uvm_component parent);
        super.new(name,parent);
        reset_windows=2'b01;
        watch_channel_reset(CH);
    endfunction

    local task transact(int unsigned opcode, int unsigned channel, int unsigned status,
                        logic[1:0] windows, int unsigned completed);
        command(opcode,channel,status,windows);
        if(drained!=completed || resetting)
            `uvm_fatal("LIFECYCLE","Command returned before the expected DMA drain")
    endtask

    // Hold the Copy write response across the posted-write readback. Work
    // can synchronize now, but firmware must not report reset completion.
    local task reset_during_copy(pdma_channel driver);
        hold_copy(CH);
        fork
            transact(CONTROLREQUEST_OPCODE_RESETCHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,1);
            release_after_busy();
        join
        expect_clean(driver);
        retire_held_copy();
        $display("PDMA_DRAIN_OK channel=%0d busy_reads=%0d",CH,busy_reads);
    endtask

    task main_phase(uvm_phase phase);
        pdma_channel driver=platform.pf.channels[CH].driver;
        pdma_channel peer=platform.pf.channels[0].driver;
        uvm_reg_data_t value;
        phase.raise_objection(this);
        start_session();
        transact(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,0);
        transact(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,0);
        peer.write_reg(peer.registers.control_block.irq_block.mask_reg,1);
        reset_during_copy(driver);
        driver.configure();
        driver.sync_work_writes();
        transact(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,2);
        expect_work_denied(CH);
        driver.release_rings();
        transact(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_NOTALLOCATED,2'b01,2);
        transact(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,2);
        expect_clean(driver);
        driver.setup();
        check_copy(CH);
        transact(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,3);
        driver.release_rings();
        peer.read_reg(peer.registers.control_block.irq_block.mask_reg,value);
        if(value!==1) `uvm_fatal("PEER","Unrelated channel state changed")
        expect_work_denied(CH);
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_REGRANT_OK channel=%0d drains=%0d requests=%0d",CH,drained,sent);
        $display("PDMA_LIFECYCLE_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
