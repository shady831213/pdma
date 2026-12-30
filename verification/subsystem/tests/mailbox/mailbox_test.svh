// Both doorbells wake the real hart. The second arrives inside a
// synchronous RPC with interrupts masked. The PLIC must retain it.
class mailbox_test extends firmware_test;
    `uvm_component_utils(mailbox_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    task main_phase(uvm_phase phase);
        pf_control pf=new(bus,platform.pf.memory,platform.pf.allocator);
        phase.raise_objection(this);
        boot_hart();
        pf.publish();
        pf.notify_firmware();
        wait(bus.rpc_waiting);
        pf.notify_firmware();
        wait(bus.rpc_done && cpu.sleeps>=2);
        if(cpu.requests!=2 || bus.delivered!=2 || pf.consumed()!=0 || pf.produced()!=0)
            `uvm_fatal("MAILBOX","Spurious control activity or lost interrupt")
        cpu.finish_at_wfi();
        power_on();
        pf.release_buffers();
        $display("PDMA_MAILBOX_COMPLETE");
        phase.drop_objection(this);
    endtask
endclass
