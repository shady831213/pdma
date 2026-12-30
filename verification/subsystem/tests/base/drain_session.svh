// Observe only completed Admin transactions and visible PF publication.
// A held write must survive Work synchronization until reset actually drains.
virtual class drain_session extends control_session;
    protected int unsigned drained, busy_reads;
    protected bit resetting;
    protected word_t reset_addr;
    protected logic [CHANNELS-1:0] reset_windows;
    local pdma_task_flow held_flow;
    local pdma_task held_job;

    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction

    protected function void watch_channel_reset(int channel);
        reset_addr=ADMIN+channel_reset_offset(channel);
    endfunction

    protected function void watch_dma_reset();
        reset_windows='0;
        reset_addr=ADMIN+pdma_rtl_DmaRegistersLayout::admin_offset(CHANNELS)
                  +pdma_rtl_DmaAdminLayout::control_offset(CHANNELS)
                  +pdma_rtl_DmaControlLayout::RESET_OFFSET;
    endfunction

    virtual function void write(hart_access item);
        super.write(item);
        if($isunknown(reset_addr)) `uvm_fatal("RESET","Select an Admin reset to observe before starting firmware")
        if(item.address!=reset_addr) return;
        if(bus.opened!==reset_windows || pf.produced()!=sent-1)
            `uvm_fatal("RESET","Window reopened or success published before DMA drained")
        if(item.writing) begin
            if(resetting || item.data!==1) `uvm_fatal("RESET","Invalid reset request")
            resetting=1;
        end else begin
            if(!resetting) `uvm_fatal("RESET","Reset status read without a request")
            if(item.data===0) begin
                resetting=0;
                drained++;
            end else if(item.data===1) busy_reads++;
            else `uvm_fatal("RESET","Unexpected Admin status")
        end
    endfunction

    protected task hold_copy(int channel, function_env host=null, int unsigned dest_context=0);
        if(host==null) host=platform.pf;
        held_job=new("outstanding_copy");
        held_flow=host.channels[channel].task_flow(platform.completed);
        held_job.length=pdma_configuration::MEMORY_BEAT_BYTES;
        held_job.dest_context=dest_context;
        if(!held_flow.channel.configured) held_flow.channel.setup();
        held_flow.open(held_job);
        bus.work_active=1;
        platform.cfg.hold_write=1;
        held_flow.submit();
        wait(platform.cfg.held.size()>0);
        held_flow.channel.sync_work_writes();
        bus.draining[channel]=1;
    endtask

    protected task release_after_busy();
        wait(busy_reads>0);
        if(!resetting || pf.produced()!=sent-1 || held_job.read_fence(held_flow.memory)!==0)
            `uvm_fatal("DRAIN","Reset or successor Fence completed before AXI write response")
        platform.cfg.resume_writes();
    endtask

    protected task retire_held_copy();
        if(held_job.read_fence(held_flow.memory)!==0)
            `uvm_fatal("DRAIN","Old Fence escaped reset")
        bus.draining[held_flow.channel.channel_id]=0;
        held_flow.channel.configured=0;
        held_flow.retire_after_reset();
        bus.work_active=0;
    endtask
endclass
