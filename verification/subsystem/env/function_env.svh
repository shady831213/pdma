// A Function has its own heap, ring ownership, task checker and IRQ handler
// for each physical channel. Both Functions access the same Work register map.
class function_env extends uvm_env;
    `uvm_component_utils(function_env)
    pdma_channel_env channels[];
    pdma_memory memory;
    jvs_memory_allocator allocator;
    subsystem_configuration cfg;
    pdma_register_port work;
    pdma_managed_registers registers;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    function void build_phase(uvm_phase phase);
        jvs_memory_cfg allocation=new("allocation");
        super.build_phase(phase);
        work=pdma_register_port::type_id::create("work",this);
        work.cfg=cfg;
        registers=pdma_managed_registers::type_id::create({get_name(),"_registers"});
        registers.build(cfg.channel_count,cfg.REGISTER_WORD_BYTES);
        registers.lock_model();

        allocator=new("heap");
        allocation.model=memory;
        allocation.range=new("buffers");
        allocation.range.configurate(cfg.heap_base,cfg.heap_size);
        allocator.configurate(allocation);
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
