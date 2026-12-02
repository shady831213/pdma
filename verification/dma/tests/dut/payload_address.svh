// Keep both tasks' buffers live. Their payloads have identical low addresses
// and complementary high address bits, so truncation or aliasing is visible.
class pdma_payload_address_test extends pdma_base_test;
    `uvm_component_utils(pdma_payload_address_test)
    function new(string name,uvm_component parent); super.new(name,parent); expected_cases=3; endfunction
    local function jvs_memory_allocator payload_heap(longint unsigned base);
        jvs_memory_cfg cfg=new("payload_heap");
        jvs_memory_allocator heap=new;
        cfg.model=env.memory; cfg.range=new;
        cfg.range.configurate(base,platform.heap_size);
        heap.configurate(cfg);
        return heap;
    endfunction
    virtual task run_scenario();
        pdma_task_flow flows[3];
        jvs_memory_allocator heaps[2];
        byte signatures[3]='{8'haa,8'h55,8'hcc};
        // Return to the first region while both earlier destinations are live.
        heaps[0]=payload_heap(64'h5555_5555_5550_0000);
        heaps[1]=payload_heap(64'haaaa_aaaa_aaa0_0000);
        foreach(flows[i]) begin
            pdma_task job=new;
            job.length=2*pdma_configuration::MEMORY_BEAT_BYTES;
            job.cross_page=1; job.source_context=$urandom; job.dest_context=$urandom;
            flows[i]=env.device.task_flow(i%platform.channel_count);
            flows[i].allocator=heaps[i%2]; flows[i].open(job);
            foreach(job.expected[b]) begin
                job.expected[b]=byte'(b) ^ signatures[i];
                job.initial_data[b]=~job.expected[b];
                env.memory.write_byte(job.source_address+b,job.expected[b]);
                env.memory.write_byte(job.dest_address+b,job.initial_data[b]);
            end
        end
        if(flows[0].job.source_address[19:0]!=flows[1].job.source_address[19:0] ||
           flows[0].job.dest_address[19:0]!=flows[1].job.dest_address[19:0])
            `uvm_fatal("ADDRESS_STIMULUS","The two regions must exercise identical low-order payload addresses")
        foreach(flows[i]) begin flows[i].submit(); flows[i].expect_fence(); end
        foreach(flows[i]) begin
            pdma_task job=flows[i].job;
            foreach(job.expected[b])
                if(env.memory.read_byte(job.dest_address+b)!==job.expected[b])
                    `uvm_fatal("PAYLOAD_ALIAS","A later Copy changed an independently addressed destination")
            flows[i].close(); cases++;
        end
    endtask
endclass
