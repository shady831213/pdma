// A channel without an enabled ring still belongs to a captured maintenance
// scope. A live Wait on a peer keeps that scope observable through MMIO.
class pdma_unconfigured_drain_test extends pdma_maintenance_test;
    `uvm_component_utils(pdma_unconfigured_drain_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        if(platform.channel_count==1) begin
            pdma_channel ch=env.device.driver.channels[0];
            pdma_task_flow flow_=env.device.task_flow();
            env.device.driver.reset_channel(ch);
            env.control.request_maintenance(0,~platform.ring_context,1);
            env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_Success,0,platform.poll_limit);
            flow_.open(single_burst_copy()); flow_.submit();
            flow_.expect_fence(); flow_.close(); cases++; return;
        end
        for(int active=0;active<2;active++) begin
            pdma_task_flow flow_=env.device.task_flow(active);
            pdma_wait_task job=dependency();
            foreach(env.device.channels[c]) if(c!=active) env.device.driver.reset_channel(env.device.driver.channels[c]);
            flow_.open(job); flow_.submit(); await_head(flow_);
            env.control.request_maintenance(0,job.source_context,'1);
            foreach(env.device.channels[c]) if(c!=active) begin
                pdma_channel ch=env.device.driver.channels[c];
                uvm_status_e status;
                uvm_reg_data_t value;
                ch.registers.command_block.capacity_reg.write(status,platform.command_capacity,UVM_FRONTDOOR);
                if(status!==UVM_NOT_OK) `uvm_fatal("MAINT_CONFIG","Scoped empty ring accepted reconfiguration")
                ch.read_reg(ch.registers.command_block.capacity_reg,value);
                if(value!==0) `uvm_fatal("MAINT_CONFIG","Rejected write changed the empty ring")
            end
            job.store(env.memory,job.target_value);
            env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_Success,0,platform.poll_limit);
            flow_.expect_fence(); flow_.close();
            foreach(env.device.channels[c]) if(c!=active) env.device.driver.channels[c].configure();
        end
        cases++;
    endtask
endclass

class pdma_drain_publication_test extends pdma_maintenance_test;
    `uvm_component_utils(pdma_drain_publication_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow older=env.device.task_flow(), later=env.device.task_flow();
        pdma_wait_task target=dependency(), unrelated=dependency();
        unrelated.source_context=platform.ring_context;
        older.open(target); later.open(unrelated);
        older.submit(); await_head(older);
        env.control.request_maintenance(0,target.source_context,1);

        // SW-02 permits publication using other contexts during Drain.
        // The newer Wait and its Fence stay on the same physical ring.
        later.submit();
        if(env.control.maint_ready!==0 || target.read_fence(env.memory)!==0)
            `uvm_fatal("DRAIN_FRONTIER","Drain retired the original dependency before it was satisfied")
        target.store(env.memory,target.target_value);
        older.expect_fence();
        await_head(later);
        env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_Success,0,platform.poll_limit);
        older.close();
        unrelated.store(env.memory,unrelated.target_value);
        later.expect_fence(); later.close(); cases++;
    endtask
endclass

class pdma_contended_wait_test extends pdma_maintenance_test;
    `uvm_component_utils(pdma_contended_wait_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow flows[`PDMA_CHANNEL_COUNT];
        pdma_wait_task waits[`PDMA_CHANNEL_COUNT];
        foreach(flows[owner]) begin
            flows[owner]=env.device.task_flow(owner);
            waits[owner]=dependency();
            flows[owner].open(waits[owner]); flows[owner].submit(); await_head(flows[owner]);
        end
        env.control.request_maintenance(0,waits[0].source_context,'1);
        // The highest-numbered owner must progress even while every lower
        // owner is still polling and holds a successor Fence in its ring.
        for(int owner=platform.channel_count-1;owner>=0;owner--) begin
            if(env.control.maint_ready!==0)
                `uvm_fatal("WAIT_OWNERS","Drain finished with an unsatisfied dependency")
            for(int pending=0;pending<=owner;pending++)
                if(waits[pending].read_fence(env.memory)!==0)
                    `uvm_fatal("WAIT_OWNERS",$sformatf("Premature Fence on channel %0d",pending))
            waits[owner].store(env.memory,waits[owner].target_value);
            flows[owner].expect_fence();
        end
        env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_Success,0,platform.poll_limit);
        foreach(flows[owner]) flows[owner].close();
        cases++;
    endtask
endclass

class pdma_maintenance_backpressure_test extends pdma_maintenance_test;
    `uvm_component_utils(pdma_maintenance_backpressure_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_wait_task job=dependency();
        flow_.open(job); flow_.submit(); await_head(flow_);
        env.control.request_maintenance(0,job.source_context,1);
        fork
            env.control.request_maintenance(1,platform.ring_context,1);
            begin
                wait(env.control.maint_valid && env.control.maint_abort);
                // Keep the first operation blocked across several sampling edges.
                repeat(3) begin
                    @(negedge env.control.core_clk);
                    if(env.control.maint_ready!==0 || env.control.maint_valid!==1 ||
                       env.control.maint_status!==pdma_rtl_MaintenanceState::Status_Busy)
                        `uvm_fatal("MAINT_READY","Second request displaced the pending Drain")
                end
                job.store(env.memory,job.target_value);
                env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_Success,0,platform.poll_limit);
            end
        join
        env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_RingBound,1,platform.poll_limit);
        flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

// A faulted word still owns its context while reset drains an accepted prefetch.
// Abort must report the stopped owner. It cannot manufacture a successful drain.
class pdma_abort_parked_reset_test extends pdma_base_test;
    `uvm_component_utils(pdma_abort_parked_reset_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8;
    endfunction
    virtual task run_scenario();
        expected_cases=platform.channel_count;
        foreach(env.device.channels[i]) begin
            pdma_task_flow flow_=env.device.task_flow(i);
            pdma_task job=settings();
            Command_t records[$];
            bit [`PDMA_CHANNEL_COUNT-1:0] scope=1<<i;
            uvm_reg_data_t busy;
            job.fence_context=~platform.ring_context;
            job.expect_payload_unchanged=1;
            flow_.open(job);
            platform.hold_read_begin=flow_.channel.next_command_address()+COMMAND_SIZE;
            platform.hold_read_end=platform.hold_read_begin+1;
            inject(1,1,job.fence_address);
            records.push_back(job.fence_record()); records.push_back(job.trap_record());
            flow_.submit_records(records);
            wait(platform.held.size()==1); flow_.expect_fault();
            env.device.driver.request_channel_reset(flow_.channel);
            env.device.driver.read_reg(env.device.driver.channel_reset_reg(flow_.channel),busy);
            if(busy!==1) `uvm_fatal("ABORT_RESET","Reset lost its accepted successor fetch")
            env.control.request_maintenance(1,job.fence_context,scope);
            env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_ChannelStopped,scope,platform.poll_limit);
            if(job.read_fence(env.memory)!==0) `uvm_fatal("ABORT_RESET","Faulting Fence became visible")
            platform.hold_read_end=0; platform.held[0].suspend_response=0;
            platform.held.delete(); platform.fault_enabled=0; env.device.cancel(flow_);
            env.control.request_maintenance(0,job.fence_context,scope);
            env.control.expect_maintenance(pdma_rtl_MaintenanceState::Status_Success,0,platform.poll_limit);
            flow_.open(single_burst_copy()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
        end
    endtask
endclass
