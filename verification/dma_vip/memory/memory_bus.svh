// Both integrations use the same AXI responder and address policy. The
// platform supplies the backing store also used by its software drivers.
class pdma_memory_bus extends svt_axi_system_env;
    `uvm_component_utils(pdma_memory_bus)
    local pdma_memory_policy policy;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    function void configure_target(pdma_configuration behavior,pdma_memory memory);
        policy=new;
        policy.behavior=behavior;
        policy.memory=memory;
        uvm_config_db#(svt_axi_system_configuration)::set(this,"","cfg",behavior.system_config(0));
        svt_config_object_db#(svt_mem)::set(this,"slave*","axi_slave_mem",memory.backing);
        uvm_config_db#(pdma_configuration)::set(this,"slave[0].sequencer","behavior",behavior);
        uvm_config_db#(pdma_memory_policy)::set(this,"slave[0].sequencer","policy",policy);
        uvm_config_db#(uvm_object_wrapper)::set(this,"slave[0].sequencer.run_phase",
            "default_sequence",pdma_memory_response::type_id::get());
    endfunction
    virtual function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(slave[0].monitor,policy);
    endfunction
endclass
