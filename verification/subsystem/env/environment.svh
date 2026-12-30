class subsystem_platform extends uvm_env;
    `uvm_component_utils(subsystem_platform)
    subsystem_configuration cfg;
    uvm_analysis_port#(pdma_observation) completed;
    pdma_memory_bus target;
    pdma_register_port work;
    pdma_managed_registers registers;
    function_env pf,vf;
    pf_backing store;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction

    local function function_env requester(string name,pdma_memory memory);
        function_env host=function_env::type_id::create(name,this);
        host.cfg=cfg;
        host.memory=memory;
        host.registers=registers;
        return host;
    endfunction

    function void build_phase(uvm_phase phase);
        shared_pf pf_memory=new("pf_memory");
        pdma_memory vf_memory=new("vf_memory");
        function_memory routed;
        super.build_phase(phase);
        completed=new("completed",this);
        cfg.validate_heap();
        work=pdma_register_port::type_id::create("work",this);
        work.cfg=cfg;
        registers=pdma_managed_registers::type_id::create("registers");
        registers.build(cfg.channel_count,cfg.REGISTER_WORD_BYTES);
        registers.lock_model();

        // Only the PF store is also mapped into firmware.
        store=new;
        pf_memory.backing=store;
        vf_memory.backing=new("VF","AMBA3",cfg.MEMORY_DATA_BITS,0,0,64'hffff_ffff);
        pf=requester("pf",pf_memory);
        vf=requester("vf",vf_memory);
        routed=new(pf_memory,vf_memory);
        target=pdma_memory_bus::type_id::create("target",this);
        target.configure_target(cfg,routed);
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        work.bind_map(registers.default_map);
    endfunction
endclass
