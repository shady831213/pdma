// One physical AXI-Lite VIP endpoint and its RAL adapter.
class pdma_register_port extends uvm_env;
    `uvm_component_utils(pdma_register_port)
    svt_axi_system_env bus;
    pdma_register_adapter adapter;
    pdma_configuration cfg;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        svt_axi_system_configuration settings=cfg.system_config(1);
        super.build_phase(phase);
        uvm_config_db#(svt_axi_system_configuration)::set(this,"bus","cfg",settings);
        bus=svt_axi_system_env::type_id::create("bus",this);
        adapter=pdma_register_adapter::type_id::create("adapter");
        adapter.p_cfg=settings.master_cfg[0];
    endfunction
    function void bind_map(uvm_reg_map map);
        map.set_sequencer(bus.master[0].sequencer,adapter);
        map.set_auto_predict(1);
        map.set_check_on_read(0);
    endfunction
endclass
