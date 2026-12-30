// Keep PF control on its default space while a VF uses two translations of
// one IOVA. A denied read or write must stop only the submitting channel.
class contexts_test extends control_session;
    `uvm_component_utils(contexts_test)
    localparam int CH=0;
    local pdma_memory alternate;
    local pdma_channel guest;
    local int unsigned copies;

    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task copy_from_pasid(bit drain);
        pdma_task_flow flow_=platform.vf.channels[CH].task_flow(platform.completed);
        pdma_task job=new("vf_pasid_copy");
        job.length=93;
        job.trap_after_fence=1;
        job.source_context=2;
        job.dest_context=1;
        job.fence_context=1;
        flow_.open(job);
        foreach(job.expected[i]) begin
            alternate.write_byte(job.source_address+i,job.expected[i]);
            flow_.memory.write_byte(job.source_address+i,~job.expected[i]);
        end
        bus.work_active=1;
        platform.cfg.hold_write=drain;
        flow_.submit();
        if(drain) begin
            int unsigned observed=pending_reads;
            wait(platform.cfg.held.size()>0);
            guest.sync_work_writes();
            fork
                manage(DRAIN,VF,2);
                begin
                    // A retained write still references the context. Observe
                    // the firmware's actual Pending read, then let B return.
                    wait(pending_reads>observed);
                    if(pf.produced()!=sent-1 || job.read_fence(flow_.memory)!==0)
                        `uvm_fatal("CONTEXT","Premature drain or successor Fence")
                    platform.cfg.resume_writes();
                end
            join
        end
        flow_.expect_interrupt(TASK_SUCCESS);
        guest.sync_work_writes();
        flow_.close();
        bus.work_active=0;
        copies++;
    endtask

    local task reject(bit writing);
        pdma_task_flow flow_=platform.vf.channels[CH].task_flow(platform.completed);
        pdma_task job=new("vf_bad_context");
        job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        job.source_context=writing ? 1 : 0;
        job.dest_context=writing ? 0 : 1;
        job.fence_context=1;
        job.expect_payload_unchanged=1;
        flow_.open(job);
        bus.work_active=1;
        flow_.submit();
        flow_.expect_interrupt(TASK_ERROR,writing ? EVENT_CODE_WRITEERROR : EVENT_CODE_READERROR);
        guest.sync_work_writes();
        manage(DESTROY,VF,2,CONTROLRESPONSE_STATUS_MAINTENANCEFAILED,.failed_ch(CH));
        command(CONTROLREQUEST_OPCODE_RESETCHANNEL,CH,OK,2'b01,.target(VF));
        expect_clean(guest);
        guest.configured=0;
        flow_.close();
        bus.work_active=0;
    endtask

    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        if(`PDMA_CONTEXTS!=3) `uvm_fatal("PROFILE","Compile with --contexts 3")
        start_session();
        guest=platform.vf.channels[CH].driver;
        alternate=platform.routed.target.map_pasid(VF,0);
        manage(CREATE,PF,0,CONTROLRESPONSE_STATUS_INVALIDATTRIBUTES,DEFAULT_SPACE,1);
        manage(CREATE,PF,0);
        manage(CREATE,VF,1);
        manage(CREATE,VF,2,OK,PASID,0);
        manage(CREATE,PF,0,CONTROLRESPONSE_STATUS_NORESOURCES);
        manage(DESTROY,PF,1,CONTROLRESPONSE_STATUS_PERMISSIONDENIED);
        manage(ABORT_OP,VF,32'h4000_0001,CONTROLRESPONSE_STATUS_INVALIDCONTEXT);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,CH,OK,2'b01,.target(VF));
        platform.cfg.ring_context=1;
        guest.setup();
        guest.sync_work_writes();
        manage(DESTROY,VF,1,CONTROLRESPONSE_STATUS_CONTEXTBUSY);
        copy_from_pasid(1);
        reject(0);
        reject(1);
        copy_from_pasid(0);
        manage(ABORT_OP,VF,2);
        manage(DESTROY,VF,2);
        manage(DRAIN,VF,2,CONTROLRESPONSE_STATUS_INVALIDCONTEXT);
        manage(CREATE,PF,2,OK,PASID,'hfffff);
        manage(DRAIN,VF,2,CONTROLRESPONSE_STATUS_PERMISSIONDENIED);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,CH,OK,2'b00,.target(VF));
        guest.release_rings();
        manage(DESTROY,VF,1);
        manage(DESTROY,PF,2);
        manage(DESTROY,PF,0);
        if(bus.bindings.num()!=0 || !bus.denied_reads || !bus.denied_writes || cpu.fatal_deliveries)
            `uvm_fatal("CONTEXT","Incomplete isolation or cleanup")
        finish_session();
        $display("PDMA_CONTEXTS_OK copies=%0d denied_reads=%0d denied_writes=%0d requests=%0d",
                 copies,bus.denied_reads,bus.denied_writes,sent);
        $display("PDMA_CONTEXTS_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
