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
    protected virtual task configure_owner_return(); endtask
    protected virtual task finish_returns(pdma_task_flow owner,pdma_task_flow peer);
        env.device.cancel(owner);
        if(peer!=null) begin
            if(peer.job.read_fence(env.memory)!==0)
                `uvm_fatal("SG_RESET_PEER","A foreign list receipt completed the peer")
            platform.held[1].suspend_response=0;
            peer.expect_fence(); peer.close();
        end
    endtask
    virtual task run_scenario();
        pdma_task_flow owner=env.device.task_flow(), peer;
        pdma_sg_task old_job=new, peer_job=new;
        uvm_reg_data_t busy;
        old_job.expect_payload_unchanged=1;
        owner.open(old_job); hold_list_tail(old_job,old_job.START);
        configure_owner_return();
        owner.submit(); await_hold(1);
        env.device.driver.request_channel_reset(owner.channel);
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
        env.device.driver.read_reg(env.device.driver.channel_reset_reg(owner.channel),busy);
        if(busy!==1 || old_job.read_fence(env.memory)!==0)
            `uvm_fatal("SG_RESET_EARLY","Owner reset or Fence completed with its list read held")
        platform.hold_read_end=0;
        platform.held[0].suspend_response=0;
        finish_returns(owner,peer);
        platform.held.delete();
        owner.open(settings()); owner.submit(); owner.expect_fence(); owner.close(); cases++;
    endtask
endclass

class pdma_sg_reset_malformed_receipt_test extends pdma_sg_reset_receipt_test;
    `uvm_component_utils(pdma_sg_reset_malformed_receipt_test)
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    protected virtual task configure_owner_return();
        platform.inject_okay[0]=1;
        inject(0,1,platform.hold_read_begin);
    endtask
    protected virtual task finish_returns(pdma_task_flow owner,pdma_task_flow peer);
        jvs_irq_result_trans irq;
        pdma_result observation;
        uvm_reg_data_t producer;
        env.device.fatal_irq.handler.get_irq_result(irq,platform.irq_timeout_ns);
        if(irq==null || !$cast(observation,irq.attr) || observation==null)
            `uvm_fatal("SG_RESET_FATAL","Missing device fatal observation on the late list read")
        if(observation.outcome!=TASK_FATAL || observation.code!==pdma_rtl_DmaControlLayout::FATAL_CODE_INTERNAL ||
           platform.injected!=1)
            `uvm_fatal("SG_RESET_FATAL","Late malformed list response did not raise internal device fatal")
        foreach(env.device.driver.channels[i]) begin
            pdma_channel ch=env.device.driver.channels[i];
            ch.read_reg(ch.registers.event_block.producer_reg,producer);
            if(producer!==0) `uvm_fatal("SG_RESET_EVENT","A protocol violation published a channel event")
        end
        if(owner.job.read_fence(env.memory)!==0 || (peer!=null && peer.job.read_fence(env.memory)!==0))
            `uvm_fatal("SG_RESET_FENCE","A cancelled or unfinished SG command signalled its Fence")
        platform.fault_enabled=0;
        env.device.driver.request_reset();
        if(peer!=null) platform.held[1].suspend_response=0;
        env.device.cancel(owner, 1);
        if(peer!=null) env.device.cancel(peer, 1);
    endtask
endclass

// Move a channel reset across metadata return, decode and the first payload
// offer. All observations are at the memory interface or the software boundary.
class pdma_sg_reset_walk_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_reset_walk_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.delay_max=0; platform.memory_default_ready=1;
    endfunction
    virtual task run_scenario();
        // Every channel can receive reset on the edge that installs a span.
        expected_cases=2*16*platform.channel_count;
        foreach(env.device.channels[ch]) reset_during_walk(ch);
    endtask
    local task reset_during_walk(int unsigned owner);
        pdma_task_flow flow_=env.device.task_flow(owner);
        int beat_bytes=pdma_configuration::MEMORY_BEAT_BYTES<8 ? pdma_configuration::MEMORY_BEAT_BYTES : 8;
        for(int pass_no=0;pass_no<2;pass_no++) begin
            for(int skew=-6;skew<10;skew++) begin
                pdma_sg_task job=new;
                job.expect_payload_unchanged=(pass_no==0);
                flow_.open(job);
                platform.hold_read_end=job.tables[1].address+(job.START+1)*SEGMENT_SIZE;
                platform.hold_read_begin=platform.hold_read_end-beat_bytes;
                flow_.submit(); wait(platform.held.size()==1);
                if(pass_no==1) begin
                    // The first visit validates the tables. The second constructs a span.
                    platform.held[0].suspend_response=0; platform.held.delete();
                    wait(platform.held.size()==1);
                end
                platform.hold_read_end=0;
                fork
                    begin
                        if(skew>0) repeat(skew) @(posedge env.control.core_clk);
                        env.device.driver.request_channel_reset(flow_.channel);
                    end
                    begin
                        if(skew<0) repeat(-skew) @(posedge env.control.core_clk);
                        platform.held[0].suspend_response=0;
                    end
                join
                platform.held.delete();
                if(job.read_fence(env.memory)!==0) `uvm_fatal("SG_RESET_WALK","Fence overtook the interrupted SG Copy")
                env.device.cancel(flow_); cases++;
            end
        end
        begin
            pdma_sg_task next_job=new;
            flow_.open(next_job); flow_.submit(); flow_.expect_fence(); flow_.close();
        end
    endtask
endclass

// Interrupt the first accepted span write as its B crosses into the core.
class pdma_sg_span_reset_test extends pdma_base_test;
    `uvm_component_utils(pdma_sg_span_reset_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.delay_max=0; platform.memory_default_ready=1;
        clocks.select_mode("target"); clocks.jitter='{default:0}; clocks.period_ns[1]=16*clocks.period_ns[2];
    endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        int unsigned beat_bytes=pdma_configuration::MEMORY_BEAT_BYTES;
        expected_cases=15;
        for(int skew=-5;skew<10;skew++) begin
            pdma_sg_task job=new;
            job.length=2*beat_bytes; job.source_first=beat_bytes; job.dest_first=beat_bytes;
            flow_.open(job); platform.hold_write=1; flow_.submit();
            wait(platform.held.size()==1);
            if(platform.held[0].addr!=job.address_at(1,0))
                `uvm_fatal("SG_RESET_SPAN","First write did not address first destination span")
            platform.hold_write=0;
            fork
                begin
                    if(skew>0) repeat(skew) @(posedge env.control.core_clk);
                    env.device.driver.request_channel_reset(flow_.channel);
                end
                begin
                    if(skew<0) repeat(-skew) @(posedge env.control.core_clk);
                    platform.held[0].suspend_response=0;
                end
            join
            if(job.read_fence(env.memory)!==0) `uvm_fatal("SG_RESET_SPAN","Fence overtook the interrupted second span")
            for(int i=0;i<beat_bytes;i++)
                if(env.memory.read_byte(job.address_at(1,i))!==job.expected[i])
                    `uvm_fatal("SG_RESET_DATA","Accepted first-span write lost its data")
            platform.held.delete(); env.device.cancel(flow_); cases++;
        end
        begin
            pdma_sg_task next_job=new;
            flow_.open(next_job); flow_.submit(); flow_.expect_fence(); flow_.close();
        end
    endtask
endclass
