// Independent scenario classes keep the regression parallelizable. Expectations
// use task identity/data and software-visible lifecycle, not RTL slot timing.
class pdma_multichannel_copy_test extends pdma_base_test;
    `uvm_component_utils(pdma_multichannel_copy_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
        expected_cases=platform.channel_count*3;
    endfunction
    virtual task run_scenario();
        repeat(3) begin
            pdma_task_flow flows[]=new[platform.channel_count];
            foreach(flows[i]) begin
                flows[i]=env.device.task_flow(i); flows[i].open(settings(0,1)); flows[i].submit();
            end
            foreach(flows[i]) begin flows[i].expect_fence(); flows[i].close(); cases++; end
        end
    endtask
endclass

// Place the first descriptor across a page, prepublish every ring, then
// enable the owners faster than the memory clock can drain their fetches.
class pdma_fetch_pressure_test extends pdma_base_test;
    `uvm_component_utils(pdma_fetch_pressure_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        clocks.select_mode("target"); clocks.jitter='{default:0};
        clocks.period_ns[2]=128*clocks.period_ns[0];
        platform.fence_poll_interval=clocks.period_ns[2]*1ns;
        platform.command_ring_address=platform.heap_base+
            pdma_configuration::AXI_BOUNDARY_BYTES-COMMAND_ALIGNMENT;
        expected_cases=platform.channel_count;
    endfunction
    virtual task run_scenario();
        pdma_task_flow flows[]=new[platform.channel_count];
        foreach(flows[i]) begin
            pdma_channel ch=env.device.driver.channels[i];
            pdma_task job=settings(2*pdma_configuration::MEMORY_BEAT_BYTES);
            job.payload_alignment=pdma_configuration::MEMORY_BEAT_BYTES;
            ch.write_reg(ch.registers.control_block.config_block.enable_reg,0);
            flows[i]=env.device.task_flow(i); flows[i].open(job); flows[i].submit();
        end
        foreach(flows[i]) begin
            pdma_channel ch=flows[i].channel;
            ch.write_reg(ch.registers.control_block.config_block.enable_reg,1);
        end
        foreach(flows[i]) begin flows[i].expect_fence(); flows[i].close(); cases++; end
    endtask
endclass

class pdma_multichannel_park_test extends pdma_base_test;
    `uvm_component_utils(pdma_multichannel_park_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
        expected_cases=platform.channel_count+1;
    endfunction
    virtual task run_scenario();
        pdma_task_flow flows[]=new[platform.channel_count];
        // Park every owner except the final peer, retaining a full write burst.
        foreach(flows[i]) begin
            pdma_task job=single_burst_copy();
            flows[i]=env.device.task_flow(i); flows[i].open(job);
            if(i+1<flows.size()) inject(1,1,job.dest_address);
            else platform.fault_enabled=0;
            flows[i].submit();
            if(i+1<flows.size()) flows[i].expect_fault();
            else flows[i].expect_fence();
        end
        platform.fault_enabled=0;
        if(flows.size()>1) begin
            env.device.driver.request_channel_reset(flows[0].channel); env.device.cancel(flows[0]); cases++;
        end else begin flows[0].close(); cases++; end
        // No source reread is permitted for the retained successful reads.
        for(int i=1;i+1<flows.size();i++) begin
            foreach(flows[i].job.expected[b]) env.memory.write_byte(flows[i].job.source_address+b,~flows[i].job.expected[b]);
            flows[i].channel.resume_task();
            flows[i].channel.await_reg(flows[i].channel.registers.control_block.recovery_block.fault_status_reg,1,0);
            flows[i].expect_fence(); flows[i].close(); cases++;
        end
        if(flows.size()>1) begin flows[flows.size()-1].close(); cases++; end
        flows[0]=env.device.task_flow(0); flows[0].open(settings(128)); flows[0].submit();
        flows[0].expect_fence(); flows[0].close(); cases++;
    endtask
endclass

class pdma_multichannel_reset_test extends pdma_base_test;
    `uvm_component_utils(pdma_multichannel_reset_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
        expected_cases=platform.channel_count+1;
    endfunction
    virtual task run_scenario();
        pdma_task_flow flows[]=new[platform.channel_count];
        bit[31:0] busy;
        foreach(flows[i]) begin flows[i]=env.device.task_flow(i); flows[i].open(settings(512)); end
        platform.hold_write=1; flows[0].submit();
        wait(platform.held.size()!=0);
        env.device.driver.request_channel_reset(flows[0].channel);
        env.device.driver.read_reg(env.device.driver.channel_reset_reg(flows[0].channel),busy);
        if(!busy[0]) `uvm_fatal("RESET_DRAIN","Target reset completed with an outstanding write")
        // Queue peers while the old owner's responses are still retained. Their IDs
        // are independent while they still share the bounded response trackers.
        for(int i=1;i<flows.size();i++) flows[i].submit();
        platform.hold_write=0;
        foreach(platform.held[i]) platform.held[i].suspend_response=0;
        platform.held.delete(); env.device.cancel(flows[0]); cases++;
        for(int i=1;i<flows.size();i++) begin flows[i].expect_fence(); flows[i].close(); cases++; end
        flows[0]=env.device.task_flow(0); flows[0].open(settings(64)); flows[0].submit();
        flows[0].expect_fence(); flows[0].close(); cases++;
    endtask
endclass

// Hold exactly one old B. A peer Fence becomes observable only after the peer
// Copy's B, so its marker proves real BID overtaking with the target in reset.
class pdma_reset_reordered_b_test extends pdma_base_test;
    `uvm_component_utils(pdma_reset_reordered_b_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
        expected_cases=2;
    endfunction
    protected virtual function pdma_task old_command(); return single_burst_copy(); endfunction
    virtual task run_scenario();
        pdma_task_flow old=env.device.task_flow(0);
        int peer_id=platform.channel_count>1 ? 1 : 0;
        pdma_task_flow peer=env.device.task_flow(peer_id);
        bit independent=peer_id!=0 && `PDMA_WRITE_OUTSTANDING>1;
        uvm_reg_data_t busy;
        old.open(old_command()); platform.hold_write=1; old.submit();
        wait(platform.held.size()==1);
        platform.hold_write=0;
        env.device.driver.request_channel_reset(old.channel);
        if(independent) begin
            peer.open(single_burst_copy()); peer.submit(); peer.expect_fence();
        end
        env.device.driver.read_reg(env.device.driver.channel_reset_reg(old.channel),busy);
        if(!busy[0]) `uvm_fatal("RESET_DRAIN","Reset completed while its B was withheld")
        platform.held[0].suspend_response=0; platform.held.delete();
        env.device.cancel(old); cases++;
        if(!independent) begin
            peer.open(single_burst_copy()); peer.submit(); peer.expect_fence();
        end
        peer.close(); cases++;
    endtask
endclass

// A peer ordinary B may bypass a resetting channel's outstanding Atomic R/B.
class pdma_atomic_reset_peer_copy_test extends pdma_reset_reordered_b_test;
    `uvm_component_utils(pdma_atomic_reset_peer_copy_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    protected virtual function pdma_task old_command();
        pdma_atomic_task job=new;
        job.select_width(`PDMA_ATOMIC64,0); job.operation=ATOMICCOMMAND_OPERATION_EXCHANGE;
        job.initial_word=0; job.value=1; job.expected_word=1;
        return job;
    endfunction
    virtual task run_scenario();
        if(`PDMA_ATOMIC64 || `PDMA_ATOMIC32) super.run_scenario();
        else begin
            pdma_task_flow old=env.device.task_flow();
            expected_cases=1;
            old.open(old_command()); old.job.expect_payload_unchanged=1; old.submit();
            old.expect_error(EVENT_CODE_UNSUPPORTED); env.device.driver.reset_channel(old.channel); old.close(); cases++;
        end
    endtask
endclass

class pdma_multichannel_irq_test extends pdma_base_test;
    `uvm_component_utils(pdma_multichannel_irq_test)
    function new(string name,uvm_component parent); super.new(name,parent); interrupt_driven=1; endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); expected_cases=platform.channel_count;
    endfunction
    virtual task run_scenario();
        pdma_task_flow flows[]=new[platform.channel_count];
        foreach(flows[i]) begin
            pdma_task job=unavailable_command();
            flows[i]=env.device.task_flow(i); flows[i].open(job);
        end
        // Channel notification enables must not depend on the global-fatal mask.
        env.device.driver.write_reg(env.device.driver.registers.irq_enable_reg,0);
        // Hold only channel zero's software event consumer while its IRQ is delivered.
        flows[0].channel.isr_service.get();
        foreach(flows[i]) flows[i].submit();
        // Channel zero's ISR is deliberately held. Observe its asserted pin
        // while peer software waits on the independent handler result queues.
        repeat(platform.poll_limit) begin
            if(env.control.irq[0]===1) break;
            @(posedge env.control.core_clk);
        end
        if(env.control.irq[0]!==1) `uvm_fatal("CHANNEL_IRQ_LEVEL","Stopped channel lost its asserted IRQ")
        for(int i=1;i<flows.size();i++) begin
            flows[i].expect_interrupt(TASK_ERROR,EVENT_CODE_UNSUPPORTED);
        end
        if(flows[0].channel.delivered!=0) `uvm_fatal("CHANNEL_ISR_BLOCK","Blocked handler completed early")
        flows[0].channel.isr_service.put();
        flows[0].expect_interrupt(TASK_ERROR,EVENT_CODE_UNSUPPORTED);
        foreach(flows[i]) begin
            if(flows[i].channel.delivered!=1) `uvm_fatal("CHANNEL_IRQ_COUNT","Wrong channel interrupt count")
            env.device.driver.reset_channel(flows[i].channel); flows[i].close(); cases++;
        end
        if(env.device.driver.fatal_irqs_serviced!=0) `uvm_fatal("CHANNEL_IRQ_SCOPE","Channel error delivered as device fatal")
    endtask
endclass

class pdma_multichannel_throughput_test extends pdma_throughput_test;
    `uvm_component_utils(pdma_multichannel_throughput_test)
    pdma_performance metrics[];
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); expected_cases=platform.channel_count;
        metrics=new[platform.channel_count]; metrics[0]=performance;
        for(int i=1;i<metrics.size();i++) metrics[i]=new($sformatf("performance_%0d",i),this);
    endfunction
    virtual function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        for(int i=1;i<metrics.size();i++) metrics[i].attach(env.memory_bus.slave[0].monitor);
    endfunction
    virtual task run_scenario();
        pdma_task_flow flows[]=new[platform.channel_count];
        foreach(flows[i]) begin
            pdma_task job=settings(transfer_bytes); job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
            flows[i]=env.device.task_flow(i); flows[i].open(job);
            metrics[i].begin_task(job,clocks.period_ns[2]*1ns,flows[i].channel.next_command_address());
            flows[i].submit();
        end
        foreach(flows[i]) begin
            flows[i].expect_fence(); metrics[i].finish(write_latency_budget(),1);
            flows[i].close(); cases++;
        end
        begin
            realtime first_descriptor=metrics[0].descriptor_at, last_fence=metrics[0].fence_at;
            longint unsigned payload_bytes=0;
            foreach(metrics[i]) begin
                if(metrics[i].descriptor_at<first_descriptor) first_descriptor=metrics[i].descriptor_at;
                if(metrics[i].fence_at>last_fence) last_fence=metrics[i].fence_at;
                payload_bytes+=metrics[i].job.length;
            end
            `uvm_info("COPY_MULTI_BATCH",$sformatf("channels=%0d payload_bytes=%0d first_descriptor_to_last_fence_cycles=%0.0f",
                metrics.size(),payload_bytes,(last_fence-first_descriptor)/(clocks.period_ns[2]*1ns)),UVM_NONE)
        end
    endtask
endclass
