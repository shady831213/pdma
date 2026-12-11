// Reboot only after all channels have drained and released their rings.
// Each boot checks the platform interface before submitting maintenance work.
class pdma_maintenance_power_cycle_test extends pdma_base_test;
    `uvm_component_utils(pdma_maintenance_power_cycle_test)
    protected Status terminal;
    protected bit [`PDMA_CHANNEL_COUNT-1:0] failed;
    function new(string name,uvm_component parent);
        super.new(name,parent);
        expected_cases=4; // Three retained results, then a final clean boot.
    endfunction

    virtual task run_scenario();
        int owner=platform.channel_count-1;
        bit [`PDMA_CHANNEL_COUNT-1:0] scope=1<<owner;
        pdma_task_flow flow_=env.device.task_flow(owner);
        if(env.control.maint_ready!==1 || env.control.maint_status!==Status_Idle || env.control.maint_failed!=='0)
            `uvm_fatal("MAINT_BOOT","Cold reset did not clear maintenance status and failed-channel bitmap")
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close();
        case(cases)
            0: begin
                terminal=Status_Success; failed='0;
                env.control.request_maintenance(0,~platform.ring_context,scope);
            end
            1: begin
                terminal=Status_RingBound; failed=scope;
                env.control.request_maintenance(0,platform.ring_context,scope);
            end
            2: begin
                terminal=Status_ChannelStopped; failed=scope;
                flow_.open(unavailable_command()); flow_.submit(); flow_.expect_error(EVENT_CODE_UNSUPPORTED);
                env.control.request_maintenance(0,~platform.ring_context,scope);
            end
        endcase
        if(cases<expected_cases-1) env.control.expect_maintenance(terminal,failed,platform.poll_limit);
        if(cases==2) begin
            env.device.driver.reset_channel(flow_.channel); flow_.close();
            env.control.timer_available=1;
        end
        cases++;
    endtask

    virtual task post_main_phase(uvm_phase phase);
        // The normal main-phase teardown issued a software reset to every channel.
        if(cases<expected_cases) begin
            if(env.control.maint_ready!==1 || env.control.maint_status!==terminal || env.control.maint_failed!==failed)
                `uvm_fatal("MAINT_RETAIN","Channel reset lost the retained maintenance result or bitmap")
            phase.jump(uvm_reset_phase::get());
        end
    endtask
endclass
