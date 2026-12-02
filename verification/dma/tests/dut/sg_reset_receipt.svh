// A reset owner still owes its accepted list read. Deliver that R while the
// peer is assembling a different entry, then check both commands in software.
class pdma_sg_reset_receipt_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_reset_receipt_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
    endfunction
    local task hold_list_tail(pdma_sg_task job,int entry);
        // The walker reads at most a 64-bit word of the 16-byte entry at once.
        int bytes=pdma_configuration::MEMORY_BEAT_BYTES<8 ? pdma_configuration::MEMORY_BEAT_BYTES : 8;
        platform.hold_read_end=job.tables[0].address+(entry+1)*SEGMENT_SIZE;
        platform.hold_read_begin=platform.hold_read_end-bytes;
    endtask
    local task await_hold(int count);
        repeat(platform.poll_limit) begin
            if(platform.held.size()==count) return;
            @(posedge env.control.bus_clk);
        end
        `uvm_fatal("SG_RESET_STIMULUS","Expected list read did not reach the memory responder")
    endtask
    virtual task run_scenario();
        pdma_task_flow owner=env.device.task_flow(), peer;
        pdma_sg_task old_job=new, peer_job=new;
        uvm_reg_data_t busy;
        old_job.expect_payload_unchanged=1;
        owner.open(old_job); hold_list_tail(old_job,old_job.START);
        owner.submit(); await_hold(1);
        owner.channel.request_reset();
        if(platform.channel_count>1 && `PDMA_READ_OUTSTANDING>1) begin
            pdma_read_witness first_payload=new;
            svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
            peer=env.device.task_flow(platform.channel_count-1);
            peer.open(peer_job);
            // Wait until validation is finished. This next entry supplies a
            // payload address, so corruption cannot be hidden by a later walk.
            first_payload.address=peer_job.address_at(0,0);
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,first_payload);
            peer.submit(); wait(first_payload.accepted);
            hold_list_tail(peer_job,peer_job.SECOND);
            uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,first_payload);
            await_hold(2);
        end
        owner.channel.read_reg(owner.channel.admin.reset_reg,busy);
        if(busy!==1 || old_job.read_fence(env.memory)!==0)
            `uvm_fatal("SG_RESET_EARLY","Owner reset or Fence completed with its list read held")
        platform.hold_read_end=0;
        platform.held[0].suspend_response=0;
        owner.cancel();
        if(peer!=null) begin
            if(peer_job.read_fence(env.memory)!==0)
                `uvm_fatal("SG_RESET_PEER","A foreign list receipt completed the peer")
            platform.held[1].suspend_response=0;
            peer.expect_fence(); peer.close();
        end
        platform.held.delete();
        owner.open(settings()); owner.submit(); owner.expect_fence(); owner.close(); cases++;
    endtask
endclass
