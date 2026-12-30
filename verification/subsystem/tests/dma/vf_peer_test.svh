// Work has one master. Keep the VF Trap masked until its software can
// service it, while both Functions have live DMA transactions.
class vf_peer_test extends channel_session;
    `uvm_component_utils(vf_peer_test)
    localparam int VF=1, PF=0, VF_CH=0, PF_CH=1;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task submit(pdma_task_flow flow_,bit mask_trap);
        pdma_task job=new("peer_copy");
        job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        job.trap_after_fence=1;
        flow_.channel.setup();
        if(mask_trap)
            flow_.channel.write_reg(flow_.channel.registers.control_block.irq_block.mask_reg,
                1<<pdma_rtl_ChannelIrqMaskLayout::VALUE_TRAP_LSB);
        flow_.open(job);
        flow_.submit();
    endtask

    // The VF Fence is necessarily issued after the stalled B response.
    // Its memory identity must follow the channel even with PF on Work.
    local task observe_vf_fence(longint unsigned address);
        do @(posedge bus.clk);
        while(!(bus.memory.awvalid && bus.memory.awready && bus.memory.awaddr==address &&
                bus.memory_aw_function==VF));
        if(bus.work_aw_function!=PF) `uvm_fatal("VF_PEER","Fence did not overlap PF ownership of Work")
    endtask

    task main_phase(uvm_phase phase);
        pdma_task_flow guest=platform.vf.channels[VF_CH].task_flow(platform.completed);
        pdma_task_flow host=platform.pf.channels[PF_CH].task_flow(platform.completed);
        int unsigned reads;
        phase.raise_objection(this);
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,VF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01,.target(VF));
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,PF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11);
        bus.work_active=1;
        select_work(VF);
        platform.cfg.hold_write=1;
        submit(guest,1);
        wait(platform.cfg.held.size()>0);
        guest.channel.sync_work_writes();

        select_work(PF);
        reads=platform.store.reads;
        submit(host,0);
        // The PF can fetch a descriptor while the VF owns the engine.
        wait(platform.store.reads>reads);
        platform.cfg.resume_writes();
        fork
            observe_vf_fence(guest.job.fence_address);
            host.expect_interrupt(TASK_SUCCESS);
        join
        host.channel.sync_work_writes();
        if(guest.channel.delivered!=0) `uvm_fatal("VF_PEER","Masked VF interrupt serviced")
        select_work(VF);
        guest.channel.write_reg(guest.channel.registers.control_block.irq_block.mask_reg,0);
        guest.expect_interrupt(TASK_SUCCESS);
        guest.channel.sync_work_writes();
        if(guest.channel.delivered!=1 || host.channel.delivered!=1)
            `uvm_fatal("VF_PEER","Missing or duplicate channel IRQ")
        guest.close();
        host.close();
        bus.work_active=0;
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,VF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b10,.target(VF));
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,PF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b00);
        guest.channel.release_rings();
        host.channel.release_rings();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_VF_PEER_OK pf_irq=%0d vf_irq=%0d requests=%0d",
                 host.channel.delivered,guest.channel.delivered,sent);
        $display("PDMA_VF_PEER_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
