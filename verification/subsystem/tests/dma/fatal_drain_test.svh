// One channel owns an outstanding write. A second channel hits a global
// fault while fetching a command. Containment can precede drain, reuse cannot.
class fatal_drain_test extends fatal_session;
    `uvm_component_utils(fatal_drain_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
        reset_windows='0;
        reset_addr=ADMIN+pdma_rtl_DmaRegistersLayout::admin_offset(CHANNELS)
                  +pdma_rtl_DmaAdminLayout::control_offset(CHANNELS)
                  +pdma_rtl_DmaControlLayout::RESET_OFFSET;
    endfunction

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        prepare_peer_fault();
        inject_and_observe_fatal();
        fork
            command(CONTROLREQUEST_OPCODE_RESETDMA,0,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
            release_after_busy();
        join
        verify_recovery();
        $display("PDMA_FATAL_DRAIN_OK busy_reads=%0d requests=%0d",busy_reads,sent);
        $display("PDMA_FATAL_DRAIN_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
