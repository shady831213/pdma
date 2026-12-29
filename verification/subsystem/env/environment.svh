// One PF address space and one allocator, shared by management rings,
// channel rings, test payloads and the bus target. No CPU or DMA shadow.
class subsystem_platform extends uvm_env;
    `uvm_component_utils(subsystem_platform)
    subsystem_configuration cfg;
    uvm_analysis_port#(pdma_observation) completed;
    pdma_memory_bus target;
    pdma_register_port work;
    pdma_managed_registers registers;
    pdma_channel_env channels[];
    pf_backing store;
    shared_pf memory;
    jvs_memory_allocator allocator;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    function void build_phase(uvm_phase phase);
        jvs_memory_cfg allocation=new("pf");
        super.build_phase(phase);
        completed=new("completed",this);
        cfg.validate_heap();
        store=new;
        memory=new("pf_memory");
        memory.backing=store;
        allocator=new("pf_heap");
        allocation.model=memory;
        allocation.range=new("control_and_data");
        allocation.range.configurate(cfg.heap_base,cfg.heap_size);
        allocator.configurate(allocation);
        target=pdma_memory_bus::type_id::create("target",this);
        target.configure_target(cfg,memory);
        work=pdma_register_port::type_id::create("work",this);
        work.cfg=cfg;
        registers=pdma_managed_registers::type_id::create("registers");
        registers.build(cfg.channel_count,cfg.REGISTER_WORD_BYTES);
        registers.lock_model();
        channels=new[cfg.channel_count];
        foreach(channels[i]) begin
            pdma_channel driver=new($sformatf("channel_%0d",i));
            driver.bind_registers(registers.channels_block[i],i);
            driver.cfg=cfg; driver.allocator=allocator; driver.memory=memory;
            driver.interrupt_driven=1;
            channels[i]=pdma_channel_env::type_id::create(driver.get_name(),this);
            channels[i].driver=driver;
        end
    endfunction
    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        work.bind_map(registers.default_map);
    endfunction
endclass
