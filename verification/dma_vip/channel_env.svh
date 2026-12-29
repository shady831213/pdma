class pdma_channel_env extends uvm_env;
    `uvm_component_utils(pdma_channel_env)
    pdma_channel driver;
    pdma_irq_env #(pdma_channel) irq;
    pdma_task_checker checker_;
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        checker_=pdma_task_checker::type_id::create("checker",this);
        checker_.channel_id=driver.channel_id;
        checker_.irq_service.set_inst_name(get_full_name());
        irq=pdma_irq_env#(pdma_channel)::type_id::create("irq",this);
        irq.handler=new(driver);
    endfunction

    function pdma_task_flow task_flow(uvm_analysis_port#(pdma_observation) observations);
        pdma_task_flow flow_=pdma_task_flow::type_id::create("task_flow");
        flow_.channel=driver;
        flow_.irq_handler=irq.handler;
        flow_.checker_=checker_;
        flow_.memory=driver.memory;
        flow_.allocator=driver.allocator;
        flow_.observations=observations;
        return flow_;
    endfunction
endclass
