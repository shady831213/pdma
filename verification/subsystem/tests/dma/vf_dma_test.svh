// Exercise both Functions on the same physical channel. The PF alone owns
// management, even when the VF owns the data path and its interrupt.
class vf_dma_test extends drain_session;
    `uvm_component_utils(vf_dma_test)
    localparam int CH=0, PF=0, VF=1;
    function new(string name,uvm_component parent);
        super.new(name,parent);
        watch_channel_reset(CH);
        reset_windows='0;
    endfunction

    local task isolated_copy();
        pdma_task job=new("vf_copy");
        pdma_task_flow flow_=platform.vf.channels[CH].task_flow(platform.completed);
        byte unsigned original[];
        int unsigned reads=platform.store.reads, writes=platform.store.writes;
        job.length=137;
        job.trap_after_fence=1;
        flow_.open(job);
        // The PF is idle. Its control buffers may overlap these IOVAs, so
        // sample them without seeding or reserving anything in the PF heap.
        original=new[job.length];
        foreach(original[i]) begin
            original[i]=platform.pf.memory.read_byte(job.dest_address+i);
            job.expected[i]=~original[i];
            job.initial_data[i]=original[i];
            flow_.memory.write_byte(job.source_address+i,job.expected[i]);
            flow_.memory.write_byte(job.dest_address+i,original[i]);
        end
        bus.work_active=1;
        flow_.submit();
        flow_.expect_interrupt(TASK_SUCCESS);
        flow_.channel.sync_work_writes();
        foreach(original[i]) if(platform.pf.memory.read_byte(job.dest_address+i)!==original[i])
            `uvm_fatal("VF_DMA","VF write changed PF bytes at the same IOVA")
        if(platform.store.reads!=reads || platform.store.writes!=writes ||
           platform.pf.channels[CH].driver.delivered!=0 || flow_.channel.delivered!=1)
            `uvm_fatal("VF_DMA","VF used PF memory or delivered an interrupt to the wrong handler")
        flow_.close();
        bus.work_active=0;
    endtask

    task main_phase(uvm_phase phase);
        pdma_channel guest=platform.vf.channels[CH].driver;
        pdma_channel host=platform.pf.channels[CH].driver;
        phase.raise_objection(this);
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,.target(VF));
        select_work(VF);
        guest.setup();
        isolated_copy();

        // A Work readback leaves the AXI write response outstanding. Change
        // ingress identity, then close the window and wait for a real drain.
        hold_copy(CH,platform.vf);
        select_work(PF);
        fork
            command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b00,.target(VF));
            begin
                wait(busy_reads>0);
                if(bus.owner[CH]!==VF || bus.opened[CH]!==0)
                    `uvm_fatal("VF_DMA","Lost VF binding while reset was busy")
                release_after_busy();
            end
        join
        if(drained!=1 || resetting) `uvm_fatal("VF_DMA","VF released without drain")
        retire_held_copy();
        guest.release_rings();

        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01);
        expect_clean(host);
        host.setup();
        check_copy(CH);
        if(guest.delivered!=1 || host.delivered!=1)
            `uvm_fatal("VF_DMA","Stale interrupt route after PF regrant")
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        if(drained!=2 || resetting) `uvm_fatal("VF_DMA","PF released without drain")
        host.release_rings();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_VF_DMA_OK busy_reads=%0d drains=%0d requests=%0d",busy_reads,drained,sent);
        $display("PDMA_VF_DMA_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
