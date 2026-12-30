// Stop the management CPU first. A physical reset must wait for a real
// downstream response even when no software can poll Admin or service IRQs.
class quiesce_drain_test extends control_session;
    `uvm_component_utils(quiesce_drain_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task expect_binding(bit valid);
        word_t data;
        if (!`PDMA_CONTEXTS) return;
        bus.transfer(bus.firmware,0,CONTEXT_TABLE+
            pdma_subsystem_ContextTableRegistersLayout::entries_offset(`PDMA_CONTEXTS,1)+
            pdma_subsystem_ContextEntryRegistersLayout::VALID_OFFSET,0,data);
        if(data!==valid) `uvm_fatal("QUIESCE","Unexpected lifetime of the VF binding")
    endtask

    local logic [`PDMA_ID_BITS-1:0] ids[CHANNELS];

    local task capture_write(int channel, pdma_task job);
        bit accepted;
        repeat(4096) begin
            @(posedge bus.bus_clk);
            if(bus.memory.awvalid && bus.memory.awready) begin
                if(accepted || bus.memory.awaddr!==job.dest_address || bus.memory.awlen!==0)
                    `uvm_fatal("QUIESCE","Expected one aligned write to the selected destination")
                accepted=1;
                ids[channel]=bus.memory.awid;
            end
            if(accepted && platform.cfg.held.size()==channel+1) return;
        end
        `uvm_fatal("QUIESCE",$sformatf("Missing channel %0d write, AW=%0d held=%0d",channel,accepted,platform.cfg.held.size()))
    endtask

    local task return_write(int index);
        platform.cfg.held[index].suspend_response=0;
        repeat(2048) begin
            @(posedge bus.bus_clk);
            if(bus.quiesce_ack!==0) `uvm_fatal("QUIESCE","Ack before last write")
            if(bus.memory.bvalid && bus.memory.bready) begin
                if(bus.memory.bid!==ids[index]) `uvm_fatal("QUIESCE","BID did not match released transaction")
                return;
            end
        end
        `uvm_fatal("QUIESCE","Released B failed to progress")
    endtask

    // A normal Copy retains the engine until its last B. Model an already
    // issued channel reset to let the peer run while the old B is outstanding.
    local task start_channel_reset();
        word_t data;
        bus.transfer(bus.firmware,1,window(0)+CONTROL_OPEN_OFFSET,0,data);
        bus.transfer(bus.admin,1,channel_reset_offset(0),1,data);
        bus.transfer(bus.admin,0,channel_reset_offset(0),0,data);
        if(data!==1 || bus.opened!==2'b10)
            `uvm_fatal("QUIESCE","Reset did not retain the old write")
    endtask

    task main_phase(uvm_phase phase);
        pdma_task_flow flows[CHANNELS];
        phase.raise_objection(this);
        start_session();
        if(`PDMA_CONTEXTS) manage(CREATE,VF,0);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,0,OK,2'b01,.target(VF));
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,1,OK,2'b11,.target(VF));
        cpu.finish_at_wfi();
        expect_binding(1);

        // One burst per channel. Capture sequentially so index 1 is unambiguously newer.
        bus.work_active=1;
        platform.cfg.hold_write=1;
        foreach(flows[ch]) begin
            pdma_task job=new("outstanding_copy");
            job.length=pdma_configuration::MEMORY_BEAT_BYTES;
            job.payload_alignment=job.length;
            flows[ch]=platform.vf.channels[ch].task_flow(platform.completed);
            flows[ch].channel.setup();
            flows[ch].open(job);
            fork
                capture_write(ch,job);
                flows[ch].submit();
            join
            flows[ch].channel.sync_work_writes();
            bus.draining[ch]=1;
            if(ch==0) start_channel_reset();
        end
        if(ids[0]===ids[1])
            `uvm_fatal("QUIESCE","Test requires two independent AXI IDs")
        @(negedge bus.core_clk);
        bus.quiesce_req=1;
        platform.cfg.hold_write=0;
        return_write(1);
        repeat(128) begin
            @(posedge bus.bus_clk);
            if(bus.quiesce_ack!==0 || bus.aw_outstanding!=1)
                `uvm_fatal("QUIESCE","Lost the older write during out-of-order drain")
        end
        return_write(0);
        platform.cfg.held.delete();
        await_quiescence();
        power_on();
        foreach(flows[ch]) begin
            if(flows[ch].job.read_fence(flows[ch].memory)!==0)
                `uvm_fatal("QUIESCE","Successor Fence escaped stop")
            flows[ch].channel.configured=0;
            flows[ch].retire_after_reset();
            flows[ch].channel.release_rings();
            expect_work_denied(ch,platform.vf);
        end
        bus.work_active=0;
        pf.release_buffers();
        expect_binding(0);
        check_permissions();
        $display("PDMA_QUIESCE_DRAIN_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
