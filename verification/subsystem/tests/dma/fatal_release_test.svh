// A release already accepted by firmware still owes a drain. A later
// fatal must revoke peer access before drain and prevent freeing the grant.
class fatal_release_test extends fatal_session;
    `uvm_component_utils(fatal_release_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
        watch_channel_reset(1);
        reset_windows=2'b01;
    endfunction

    virtual function void write(hart_access item);
        // Closing peer 0 is a separate MMIO transaction during containment.
        if(bus.fatal && item.writing && item.address==MANAGEMENT+window(0)+CONTROL_OPEN_OFFSET &&
           item.data===0) reset_windows[0]=0;
        super.write(item);
    endfunction

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        start_session();
        prepare_peer_fault();
        fork
            command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,1,CONTROLRESPONSE_STATUS_DEVICEFAILED,2'b00);
            begin
                wait(busy_reads>0);
                inject_and_observe_fatal();
                release_after_busy();
            end
        join
        if(drained!=1 || resetting || bus.fatal!==1)
            `uvm_fatal("RELEASE","Release escaped containment or failed to drain")
        command(CONTROLREQUEST_OPCODE_RESETDMA,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,CONTROLRESPONSE_STATUS_NORESOURCES,2'b00);
        verify_recovery();
        finish_session();
        $display("PDMA_FATAL_RELEASE_OK busy_reads=%0d requests=%0d",busy_reads,sent);
        $display("PDMA_FATAL_RELEASE_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
