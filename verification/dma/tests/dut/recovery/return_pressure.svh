// Release accumulated B responses and a peer Fetch R toward a slow core.
// The software observer checks both channels after the return burst.
class pdma_return_pressure_test extends pdma_base_test;
    `uvm_component_utils(pdma_return_pressure_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.memory_outstanding=32; platform.delay_max=0; platform.memory_default_ready=1;
        clocks.select_mode("target"); clocks.jitter='{default:0}; clocks.period_ns[1]=32*clocks.period_ns[2];
    endfunction
    virtual task run_scenario();
        // First release everything together. Then queue both peer descriptors
        // and let the read train reach the return queue before releasing B.
        localparam int WORD=pdma_configuration::MEMORY_BEAT_BYTES;
        localparam int READ_BEATS=2*COMMAND_SIZE/(WORD<8 ? WORD : 8);
        expected_cases=platform.channel_count>1 ? 2 : 1;
        pressure(0);
        if(platform.channel_count>1) pressure(READ_BEATS+2);
    endtask
    local task pressure(int unsigned write_lag);
        localparam int MAX_WRITES=`PDMA_COPY_SLOTS<`PDMA_WRITE_OUTSTANDING ? `PDMA_COPY_SLOTS : `PDMA_WRITE_OUTSTANDING;
        // Leave read credits in the VIP even if the DUT supports more than 32 writes.
        localparam int WRITES=MAX_WRITES<16 ? MAX_WRITES : 16;
        pdma_task_flow fill=env.device.task_flow(), peer;
        pdma_pattern_task job=new;
        job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        job.length=WRITES*pdma_configuration::COPY_BURST_BYTES;
        fill.open(job); platform.hold_write=1; fill.submit();
        wait(platform.held.size()>=WRITES);
        if(platform.channel_count>1) begin
            peer=env.device.task_flow(platform.channel_count-1);
            peer.open(single_burst_copy());
            platform.hold_read_begin=peer.channel.next_command_address();
            platform.hold_read_end=platform.hold_read_begin+(write_lag==0 ? 1 : 2)*COMMAND_SIZE;
            peer.submit();
            wait(platform.held.size()>WRITES);
            // Give the fetcher time to issue the available ARs. A smaller
            // prefetch window can legitimately admit fewer requests.
            if(write_lag!=0) repeat(12) @(posedge env.control.core_clk);
            if(peer.job.read_fence(env.memory)!==0) `uvm_fatal("RETURN_PRESSURE","Peer retired before descriptor return")
        end
        if(job.read_fence(env.memory)!==0) `uvm_fatal("RETURN_PRESSURE","Fill retired with B responses held")
        platform.hold_write=0; platform.hold_read_end=0;
        if(write_lag!=0) begin
            // All writes were collected before the peer submitted.
            while(platform.held.size()>WRITES) begin
                svt_axi_transaction read=platform.held.pop_back();
                read.suspend_response=0;
            end
            repeat(write_lag) @(posedge env.control.bus_clk);
        end
        foreach(platform.held[i]) platform.held[i].suspend_response=0;
        platform.held.delete();
        fill.expect_fence(); fill.close();
        if(peer!=null) begin peer.expect_fence(); peer.close(); end
        cases++;
    endtask
endclass

// Let the first W burst finish before accepting its address. Keep issuing
// Fill rows so the writer must retain a backlog of independent AW offers.
class pdma_write_data_lead_test extends pdma_base_test;
    `uvm_component_utils(pdma_write_data_lead_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        clocks.select_mode("target"); clocks.jitter='{default:0};
        platform.memory_outstanding=32;
        platform.delay_max=0;
        platform.write_address_delay=2*pdma_configuration::COPY_BURST_BEATS;
        platform.write_data_ready_delay=0;
    endfunction
    virtual task run_scenario();
        expected_cases=platform.channel_count;
        foreach(env.device.channels[ch]) exercise_writer(ch);
    endtask
    local task exercise_writer(int unsigned owner);
        pdma_task_flow flow_=env.device.task_flow(owner);
        pdma_pattern_task job=new;
        svt_axi_vif bus;
        bit data_done=0, address_done=0;
        if(!uvm_config_db#(svt_axi_vif)::get(this,"env.memory_bus","vif",bus))
            `uvm_fatal("WRITE_LEAD","Missing memory bus")
        job.length=`PDMA_WRITE_OUTSTANDING*pdma_configuration::COPY_BURST_BYTES;
        job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        flow_.open(job);
        fork
            flow_.submit();
            begin
                repeat(platform.poll_limit) begin
                    @(posedge bus.common_aclk);
                    address_done=bus.slave_if[0].awvalid && bus.slave_if[0].awready;
                    if(address_done) break;
                    if(bus.slave_if[0].wvalid && bus.slave_if[0].wready && bus.slave_if[0].wlast)
                        data_done=1;
                end
                if(!address_done || !data_done)
                    `uvm_fatal("WRITE_LEAD","Expected WLAST followed by the first AW handshake")
            end
        join
        flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

// The old owner's Fill can occupy every write tracker. A peer's Atomic
// descriptor can be admitted before credit returns. Its result must survive the old reset.
class pdma_reset_full_writer_atomic_test extends pdma_base_test;
    `uvm_component_utils(pdma_reset_full_writer_atomic_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=32; platform.delay_max=0;
    endfunction
    virtual task run_scenario();
        localparam int ROWS=`PDMA_COPY_SLOTS<`PDMA_WRITE_OUTSTANDING ? `PDMA_COPY_SLOTS : `PDMA_WRITE_OUTSTANDING;
        localparam int WRITES=ROWS<16 ? ROWS : 16;
        pdma_task_flow old=env.device.task_flow(), peer=env.device.task_flow(platform.channel_count-1);
        pdma_pattern_task fill=new;
        pdma_atomic_task atom=new;
        uvm_reg_data_t consumer,busy;
        atom.select_width(`PDMA_ATOMIC64,0);
        atom.operation=ATOMICCOMMAND_OPERATION_EXCHANGE;
        atom.initial_word=2; atom.value=5; atom.expected_word=5;
        atom.expect_payload_unchanged=!atom.supported();
        fill.length=WRITES*pdma_configuration::COPY_BURST_BYTES;
        fill.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        old.open(fill); platform.hold_write=1; old.submit();
        wait(platform.held.size()==WRITES);
        platform.hold_write=0;
        env.device.driver.request_channel_reset(old.channel);
        if(platform.channel_count>1) begin
            peer.open(atom); peer.submit();
            repeat(platform.poll_limit) begin
                peer.channel.read_reg(peer.channel.registers.command_block.consumer_reg,consumer);
                if(consumer!=0) break;
            end
            if(consumer==0) `uvm_fatal("PEER_ADMISSION","Peer could not consume its descriptor during Fill reset")
        end
        env.device.driver.read_reg(env.device.driver.channel_reset_reg(old.channel),busy);
        if(busy!==1 || fill.read_fence(env.memory)!==0)
            `uvm_fatal("WRITE_CREDIT","Reset or Fence completed before released write credit")
        foreach(platform.held[i]) platform.held[i].suspend_response=0;
        platform.held.delete(); env.device.cancel(old);
        if(platform.channel_count==1) begin peer.open(atom); peer.submit(); end
        if(atom.supported()) peer.expect_fence();
        else begin peer.expect_error(EVENT_CODE_UNSUPPORTED); env.device.driver.reset_channel(peer.channel); end
        peer.close(); cases++;
    endtask
endclass

// One channel's old R must retire against its reset even while a peer waits
// on a payload R or B with the same burst slot number.
class pdma_copy_foreign_return_test extends pdma_base_test;
    `uvm_component_utils(pdma_copy_foreign_return_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=8; expected_cases=2;
    endfunction
    virtual task run_scenario();
        bit independent=platform.channel_count>1 && `PDMA_READ_OUTSTANDING>1;
        for(int peer_write=0;peer_write<2;peer_write++) begin
            pdma_task_flow old=env.device.task_flow(), peer=env.device.task_flow(platform.channel_count-1);
            pdma_task cancelled=single_burst_copy();
            pdma_task surviving=single_burst_copy();
            uvm_reg_data_t busy;
            int previous=platform.injected;
            cancelled.expect_payload_unchanged=1;
            old.open(cancelled);
            platform.hold_read_begin=cancelled.source_address;
            platform.hold_read_end=cancelled.source_address+cancelled.length;
            inject(0,1,cancelled.source_address);
            old.submit(); wait(platform.held.size()==1);
            platform.hold_read_end=0; env.device.driver.request_channel_reset(old.channel);
            if(independent) begin
                peer.open(surviving);
                if(peer_write) platform.hold_write=1;
                else begin
                    platform.hold_read_begin=surviving.source_address;
                    platform.hold_read_end=surviving.source_address+surviving.length;
                end
                peer.submit(); wait(platform.held.size()==2);
                platform.hold_write=0; platform.hold_read_end=0;
            end
            env.device.driver.read_reg(env.device.driver.channel_reset_reg(old.channel),busy);
            if(busy!==1 || platform.injected!=previous+1)
                `uvm_fatal("FOREIGN_RETURN","Missing faulting outstanding read at reset")
            platform.held[0].suspend_response=0;
            env.device.cancel(old); platform.fault_enabled=0;
            if(independent) begin
                if(surviving.read_fence(env.memory)!==0)
                    `uvm_fatal("FOREIGN_FENCE","Peer retired with its own return still held")
                platform.held[1].suspend_response=0;
            end else begin peer.open(surviving); peer.submit(); end
            platform.held.delete(); peer.expect_fence(); peer.close(); cases++;
        end
    endtask
endclass

// A resetting Fill can leave writes in the endpoint. With three owners, a
// second resetting Fill can also occupy the engine-to-bus request queue.
class pdma_reset_queued_publication_test extends pdma_base_test;
    `uvm_component_utils(pdma_reset_queued_publication_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase); platform.memory_outstanding=32; platform.delay_max=0; platform.memory_default_ready=1;
    endfunction
    virtual task run_scenario();
        localparam int ROWS=`PDMA_COPY_SLOTS<`PDMA_WRITE_OUTSTANDING ? `PDMA_COPY_SLOTS : `PDMA_WRITE_OUTSTANDING;
        localparam int WRITES=ROWS<16 ? ROWS : 16;
        expected_cases=2;
        for(int diagnostic=0;diagnostic<=1;diagnostic++) begin
            pdma_task_flow retired[$], final_flow=env.device.task_flow(platform.channel_count-1);
            pdma_task marker=diagnostic ? unavailable_command() : settings();
            Command_t record_[$];
            for(int c=0;c<2 && c+1<platform.channel_count;c++) begin
                pdma_task_flow old=env.device.task_flow(c);
                pdma_pattern_task fill=new;
                fill.length=WRITES*pdma_configuration::COPY_BURST_BYTES;
                fill.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
                old.open(fill); platform.hold_write=1; old.submit();
                if(c==0) wait(platform.held.size()==WRITES);
                else begin
                    old.channel.await_reg(old.channel.registers.command_block.consumer_reg,'1,old.channel.producer-1);
                    repeat(4*WRITES+8) @(posedge env.control.core_clk);
                end
                env.device.driver.request_channel_reset(old.channel); retired.push_back(old);
            end
            if(!diagnostic) marker.length=0;
            final_flow.open(marker);
            if(diagnostic) final_flow.submit();
            else begin record_.push_back(marker.fence_record()); final_flow.submit_records(record_); end
            final_flow.channel.await_reg(final_flow.channel.registers.command_block.consumer_reg,'1,
                final_flow.channel.producer-(diagnostic?1:0));
            if(retired.size()!=0) begin
                foreach(retired[c]) begin
                    uvm_reg_data_t busy;
                    env.device.driver.read_reg(env.device.driver.channel_reset_reg(retired[c].channel),busy);
                    if(busy!==1) `uvm_fatal("RESET_CREDIT","A reset returned while its write was held")
                end
                if(WRITES==`PDMA_WRITE_OUTSTANDING && marker.read_fence(env.memory)!==0)
                    `uvm_fatal("RESET_CREDIT","Fence bypassed the withheld B credit")
            end
            platform.hold_write=0;
            foreach(platform.held[i]) platform.held[i].suspend_response=0;
            platform.held.delete();
            foreach(retired[c]) env.device.cancel(retired[c]);
            if(diagnostic) begin final_flow.expect_error(EVENT_CODE_UNSUPPORTED); env.device.driver.reset_channel(final_flow.channel); end
            else final_flow.expect_fence();
            final_flow.close(); cases++;
        end
    endtask
endclass
