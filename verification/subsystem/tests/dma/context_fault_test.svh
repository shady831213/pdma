// A failed Drain must preserve the VF's binding and the original command.
// The PF can manage both channels, but only the owner can resume via Work.
class context_fault_test extends control_session;
    `uvm_component_utils(context_fault_test)
    localparam int HOST_CH=0, GUEST_CH=1, HOST_RING=0, GUEST_RING=1, SOURCE=2;
    localparam bit[19:0] SOURCE_PASID='h80321;
    local pdma_memory source_space;
    local pdma_channel guest;
    local int unsigned resumed, discarded;

    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task recover(bit writing,bit discard);
        pdma_task_flow flow_=platform.vf.channels[GUEST_CH].task_flow(platform.completed);
        pdma_task job=new("vf_page_fault");
        int unsigned previous_irq=guest.delivered;
        int unsigned previous_faults=platform.cfg.injected;
        uvm_status_e status;
        uvm_reg_data_t fault;
        FaultStatus fault_status=guest.registers.control_block.recovery_block.fault_status_reg;
        uvm_reg resume=platform.pf.registers.channels_block[GUEST_CH].control_block.recovery_block.resume_reg;

        job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        job.source_context=SOURCE;
        job.dest_context=GUEST_RING;
        job.fence_context=GUEST_RING;
        job.trap_after_fence=1;
        job.expect_payload_unchanged=discard;
        flow_.open(job);
        foreach(job.expected[i]) begin
            source_space.write_byte(job.source_address+i,job.expected[i]);
            flow_.memory.write_byte(job.source_address+i,~job.expected[i]);
        end
        if(writing) platform.inject_error(flow_.memory,job.dest_address,1,1);
        else platform.inject_error(source_space,job.source_address,0,1);
        bus.work_active=1;
        // Only the Copy references SOURCE. Omit independent successors when
        // cancelling it, since Abort must not discard unrelated commands.
        if(discard) flow_.submit_records('{job.command_record()});
        else flow_.submit();
        flow_.expect_fault();
        guest.sync_work_writes();
        manage(DRAIN,VF,SOURCE,CONTROLRESPONSE_STATUS_MAINTENANCEFAILED,.failed_ch(GUEST_CH));
        platform.cfg.fault_enabled=0;
        resume.write(status,1,UVM_FRONTDOOR);
        if(status!==UVM_NOT_OK)
            `uvm_fatal("FAULT_OWNER","PF Work port resumed a VF channel")
        check_copy(HOST_CH);
        bus.work_active=1;
        guest.read_reg(fault_status,fault);
        if(fault[fault_status.faulted_field.get_lsb_pos()]!==1 ||
           platform.cfg.injected!=previous_faults+1 || guest.delivered!=previous_irq ||
           job.read_fence(flow_.memory)!==0 || pf.events_produced()!=0 || cpu.fatal_deliveries)
            `uvm_fatal("FAULT_SCOPE","Fault retried, completed or escalated without owner action")
        if(discard) begin
            manage(ABORT_OP,VF,SOURCE);
            flow_.confirm_discard();
            discarded++;
        end else begin
            guest.resume_task();
            flow_.expect_interrupt(TASK_SUCCESS);
            guest.sync_work_writes();
            manage(DRAIN,VF,SOURCE);
            resumed++;
        end
        guest.await_consumed();
        flow_.close();
        bus.work_active=0;
    endtask

    task main_phase(uvm_phase phase);
        pdma_channel host=platform.pf.channels[HOST_CH].driver;
        phase.raise_objection(this);
        start_session();
        source_space=platform.routed.target.map_pasid(VF,SOURCE_PASID);
        manage(CREATE,PF,HOST_RING);
        manage(CREATE,VF,GUEST_RING);
        manage(CREATE,VF,SOURCE,OK,PASID,SOURCE_PASID);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,HOST_CH,OK,2'b01);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,GUEST_CH,OK,2'b11,.target(VF));
        guest=platform.vf.channels[GUEST_CH].driver;
        platform.cfg.ring_context=HOST_RING;
        host.setup();
        platform.cfg.ring_context=GUEST_RING;
        guest.setup();
        recover(0,0);
        recover(0,1);
        recover(1,0);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,GUEST_CH,OK,2'b01,.target(VF));
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,HOST_CH,OK,2'b00);
        guest.release_rings();
        host.release_rings();
        manage(DESTROY,VF,SOURCE);
        manage(DESTROY,VF,GUEST_RING);
        manage(DESTROY,PF,HOST_RING);
        finish_session();
        $display("PDMA_CONTEXT_FAULT_OK faults=%0d resumed=%0d discarded=%0d requests=%0d",
                 platform.cfg.injected,resumed,discarded,sent);
        $display("PDMA_CONTEXT_FAULT_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
