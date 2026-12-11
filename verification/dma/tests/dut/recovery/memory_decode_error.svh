// DECERR can carry either access classification. A read burst is retryable
// only if every failing beat is retryable, independent of its beat order.
class pdma_memory_decode_error_test extends pdma_base_test;
    `uvm_component_utils(pdma_memory_decode_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        localparam int BEAT=pdma_configuration::MEMORY_BEAT_BYTES;
        localparam bit MULTIBEAT=pdma_configuration::COPY_BURST_BEATS>1;
        expected_cases=MULTIBEAT ? 6 : 4;
        platform.decode_error=1;
        for(int trial=0;trial<expected_cases;trial++) begin
            bit writing=trial inside {1,3};
            bit recoverable=trial inside {2,3};
            pdma_task_flow flow_=env.device.task_flow(trial%platform.channel_count);
            pdma_task job=settings(MULTIBEAT ? 2*BEAT : BEAT);
            job.payload_alignment=2*BEAT;
            flow_.open(job);
            inject(writing,recoverable,writing ? job.dest_address : job.source_address);
            if(trial==4) platform.read_beat_reasons='{1,0};
            if(trial==5) platform.read_beat_reasons='{0,1};
            flow_.submit();
            if(recoverable) begin
                flow_.expect_fault(); platform.fault_enabled=0;
                flow_.channel.resume_task(); flow_.expect_fence();
            end else begin
                flow_.expect_error(writing ? EVENT_CODE_WRITEERROR : EVENT_CODE_READERROR);
                platform.fault_enabled=0; env.device.driver.reset_channel(flow_.channel);
            end
            platform.read_beat_reasons.delete();
            flow_.close(); cases++;
        end
    endtask
endclass
