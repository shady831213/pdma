// Independent submitters use the same Work aperture, including during ISR access.
class vf_concurrent_test extends channel_session;
    `uvm_component_utils(vf_concurrent_test)
    localparam int PF_CH=0, VF_CH=1, VF=1, ROUNDS=2;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local task copy(pdma_task_flow flow_,int unsigned length);
        pdma_task job=new("concurrent_copy");
        job.length=length;
        job.trap_after_fence=1;
        flow_.open(job);
        flow_.submit();
        flow_.expect_interrupt(TASK_SUCCESS);
        flow_.close();
    endtask

    task main_phase(uvm_phase phase);
        pdma_task_flow host=platform.pf.channels[PF_CH].task_flow(platform.completed);
        pdma_task_flow guest=platform.vf.channels[VF_CH].task_flow(platform.completed);
        phase.raise_objection(this);
        start_session();
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,PF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b01);
        command(CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,VF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b11,.target(VF));
        bus.work_active=1;
        fork
            host.channel.setup();
            guest.channel.setup();
        join
        for(int i=0;i<ROUNDS;i++) begin
            fork
                copy(host,129+i);
                copy(guest,197+i);
            join
        end
        fork
            host.channel.sync_work_writes();
            guest.channel.sync_work_writes();
        join
        if(bus.work_read_contention!==1 || bus.work_write_contention!==1)
            `uvm_fatal("WORK","Both Work masters must contend on reads and writes")
        if(host.channel.delivered!=ROUNDS || guest.channel.delivered!=ROUNDS ||
           platform.pf.channels[VF_CH].driver.delivered!=0 || platform.vf.channels[PF_CH].driver.delivered!=0)
            `uvm_fatal("WORK","Incorrect Trap delivery under concurrent Work traffic")
        bus.work_active=0;
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,PF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b10);
        command(CONTROLREQUEST_OPCODE_RELEASECHANNEL,VF_CH,CONTROLRESPONSE_STATUS_SUCCESS,2'b00,.target(VF));
        host.channel.release_rings();
        guest.channel.release_rings();
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_VF_CONCURRENT_OK pf_irq=%0d vf_irq=%0d requests=%0d",
                 host.channel.delivered,guest.channel.delivered,sent);
        $display("PDMA_VF_CONCURRENT_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
