// The platform timer wraps while a Timestamp write is parked. A repaired
// command must publish its original sample; its successor Copy/Fence can
// complete only after that publication.
class pdma_timestamp_wrap_replay_test extends pdma_base_test;
    `uvm_component_utils(pdma_timestamp_wrap_replay_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        localparam bit [63:0] START=-64'd1024;
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        pdma_task job=settings();
        pdma_buffer marker=new;
        Command_t records[$];
        logic [63:0] parked,sample_;
        flow_.open(job);
        marker.allocate(flow_.allocator,8,8);
        env.memory.permit(marker.allocation.get_s_addr(),marker.address,8,job.dest_context,1,job.channel_id);
        for(int b=0;b<8;b++) env.memory.write_byte(marker.address+b,0);
        records.push_back(timestamp_record(flow_.channel.next_id++,marker.address,job.dest_context));
        records.push_back(job.command_record()); records.push_back(job.fence_record());
        env.control.start_time_at(START);
        inject(1,1,marker.address);
        flow_.submit_records(records); flow_.expect_fault();
        parked=env.control.timer_value;
        if(parked<START || env.memory.read_long(marker.address)!==0)
            `uvm_fatal("TIMESTAMP_PARK","Timestamp did not park before rollover with its target intact")
        wait(env.control.timer_value<START);
        platform.fault_enabled=0; flow_.channel.resume_task();
        flow_.expect_fence();
        sample_=env.memory.read_long(marker.address);
        if($isunknown(sample_) || sample_<START || sample_>parked)
            `uvm_fatal("TIMESTAMP_REPLAY","Completed Timestamp did not publish a pre-fault sample")
        marker.deallocate(flow_.allocator,env.memory); flow_.close(); cases++;
    endtask
endclass
