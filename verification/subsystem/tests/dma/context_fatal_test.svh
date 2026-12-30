// The pending Destroy targets only the held write. A peer using the ring
// context can continue submitting and cause a global fault during Drain.
class context_fatal_test extends fatal_session;
    `uvm_component_utils(context_fatal_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
        watch_dma_reset();
    endfunction

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        if(`PDMA_CONTEXTS<2) `uvm_fatal("PROFILE","At least two contexts required")
        start_session();
        manage(CREATE,PF,0);
        manage(CREATE,PF,1);
        prepare_peer_fault(.dest_context(1));
        fork
            manage(DESTROY,PF,1,CONTROLRESPONSE_STATUS_DEVICEFAILED);
            begin
                wait(pending_reads>0);
                if(pf.produced()!=sent-1) `uvm_fatal("CONTEXT","Early Destroy response")
                inject_and_observe_fatal();
            end
        join
        // Failure must unblock the control queue without authorizing reuse.
        // Keep B stalled through both the event and the failure response.
        if(platform.cfg.held.size()==0 || bus.opened!=='0 || !bus.fatal)
            `uvm_fatal("CONTEXT","Lost the outstanding write or containment")
        fork
            command(CONTROLREQUEST_OPCODE_RESETDMA,0,OK,2'b00);
            release_after_busy();
        join
        // A fresh lookup through firmware must still find the original owner.
        manage(DRAIN,PF,1);
        verify_recovery();
        manage(DESTROY,PF,1);
        manage(DESTROY,PF,0);
        finish_session();
        $display("PDMA_CONTEXT_FATAL_OK pending=%0d busy_reads=%0d requests=%0d",pending_reads,busy_reads,sent);
        $display("PDMA_CONTEXT_FATAL_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
