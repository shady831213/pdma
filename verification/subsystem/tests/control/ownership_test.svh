// A PF selects grant targets on one control ring. The integration supplies
// independent requester identities with Work read and write addresses.
class ownership_test extends drain_session;
    `uvm_component_utils(ownership_test)
    localparam int PF=0, VF=1, CH=0;
    function new(string name,uvm_component parent);
        super.new(name,parent);
        reset_windows=2'b10;
        watch_channel_reset(CH);
    endfunction

    local task check_direction(uvm_reg mask);
        uvm_status_e status;
        uvm_reg_data_t value;
        // A valid read identity must never authorize an unrelated write.
        bus.work_ar_function=VF;
        bus.work_aw_function=PF;
        mask.write(status,1,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("OWNER","Foreign AW accepted")
        mask.read(status,value,UVM_FRONTDOOR);
        if(status!==UVM_IS_OK || value!==0) `uvm_fatal("OWNER","Authorized AR or write exclusion failed")

        bus.work_ar_function=PF;
        bus.work_aw_function=VF;
        mask.write(status,1,UVM_FRONTDOOR);
        if(status!==UVM_IS_OK) `uvm_fatal("OWNER","Owner AW denied")
        mask.read(status,value,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK) `uvm_fatal("OWNER","Foreign AR accepted")
        bus.work_ar_function=VF;
    endtask

    task main_phase(uvm_phase phase);
        pdma_channel driver=platform.vf.channels[CH].driver;
        uvm_reg mask=driver.registers.control_block.irq_block.mask_reg;
        uvm_reg_data_t value;
        word_t ready;
        phase.raise_objection(this);
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,.target(VF));
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,1,CONTROLRESPONSE_STATUS_SUCCESS,2'b11);
        if(bus.owner[CH]!==VF || bus.owner[1]!==PF) `uvm_fatal("OWNER","Wrong initial grants")
        bus.transfer(bus.pf,0,window(CH)+STATUS_READY_OFFSET,0,ready,1);
        expect_work_denied(CH);
        check_direction(mask);
        expect_work_denied(1);
        command(CONTROLREQUEST_OPCODE_RESETCHANNEL,CH,CONTROLRESPONSE_STATUS_PERMISSIONDENIED,2'b11);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_PERMISSIONDENIED,2'b11);
        driver.read_reg(mask,value);
        if(value!==1 || drained!=0) `uvm_fatal("OWNER","Wrong target modified a live grant")
        driver.sync_work_writes();
        command(CONTROLREQUEST_OPCODE_RESETCHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,.target(VF));
        driver.read_reg(mask,value);
        if(value!==0 || drained!=1 || bus.owner[CH]!==VF) `uvm_fatal("OWNER","Owner reset failed")
        driver.sync_work_writes();
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b10,.target(VF));
        expect_work_denied(CH);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11);
        expect_work_denied(CH);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_PERMISSIONDENIED,2'b11,.target(VF));
        if(bus.owner[CH]!==PF || drained!=2) `uvm_fatal("OWNER","Reallocation lost or stale release accepted")
        select_work(PF);
        driver=platform.pf.channels[CH].driver;
        expect_clean(driver);
        driver.setup();
        check_copy(CH);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b10);
        driver.release_rings();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_OWNERSHIP_OK drains=%0d requests=%0d",drained,sent);
        $display("PDMA_OWNERSHIP_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
