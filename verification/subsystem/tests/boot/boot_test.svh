class boot_test extends firmware_test;
    `uvm_component_utils(boot_test)
    function new(string name, uvm_component parent);
        super.new(name, parent);
    endfunction
    task main_phase(uvm_phase phase);
        phase.raise_objection(this);
        boot_hart();
        cpu.finish_at_wfi();
        $display("PDMA_BOOT_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
