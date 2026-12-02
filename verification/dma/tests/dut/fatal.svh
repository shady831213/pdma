virtual class pdma_fatal_test extends pdma_base_test;
    protected bit event_failure;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        expected_cases=platform.channel_count*(platform.channel_count>1 ? 2 : 1);
    endfunction
    virtual task run_scenario();
        foreach(env.device.channels[i]) begin
            pdma_task_flow failed=env.device.task_flow(i);
            pdma_task job=event_failure ? unavailable_command() : settings(16);
            job.expect_payload_unchanged=1;
            failed.open(job);
            inject(event_failure,0,event_failure ? failed.channel.event_address : failed.channel.next_command_address());
            failed.submit();
            if(event_failure) failed.expect_interrupt(TASK_FATAL,pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_EVENTWRITE);
            else failed.expect_fatal(pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_COMMANDREAD);
            platform.fault_enabled=0;
            if(platform.channel_count>1) begin
                pdma_task_flow peer=env.device.task_flow((i+1)%platform.channel_count);
                peer.open(settings()); peer.submit(); peer.expect_fence(); peer.close(); cases++;
            end
            if(env.control.fatal_irq!==0 || env.device.driver.fatal_irqs_serviced!=0)
                `uvm_fatal("FATAL_SCOPE","Channel failure raised a device fatal interrupt")
            failed.channel.reset(); failed.close(); cases++;
        end
    endtask
endclass

class pdma_command_read_fatal_test extends pdma_fatal_test;
    `uvm_component_utils(pdma_command_read_fatal_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); event_failure=0;
    endfunction
endclass

class pdma_event_write_fatal_test extends pdma_fatal_test;
    `uvm_component_utils(pdma_event_write_fatal_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); event_failure=1; interrupt_driven=1;
    endfunction
endclass

class pdma_device_fatal_irq_test extends pdma_base_test;
    `uvm_component_utils(pdma_device_fatal_irq_test)
    function new(string name,uvm_component parent); super.new(name,parent); expected_cases=1; endfunction
    virtual task arm(pdma_task_flow failed);
        pdma_task job=settings(16);
        job.expect_payload_unchanged=1;
        failed.open(job);
        inject(0,2'b10,failed.channel.next_command_address());
    endtask
    virtual task run_scenario();
        pdma_task_flow failed=env.device.task_flow(platform.channel_count-1);
        jvs_irq_result_trans irq;
        pdma_result observation;
        uvm_reg_data_t producer;
        arm(failed);
        failed.submit();
        env.device.fatal_irq.handler.get_irq_result(irq,platform.irq_timeout_ns);
        if(irq==null) `uvm_fatal("TASK_TIMEOUT","Device fatal IRQ did not arrive")
        if(!$cast(observation,irq.attr) || observation==null)
            `uvm_fatal("DEVICE_IRQ_SERVICE","Missing device fatal observation")
        if(observation.outcome!=TASK_FATAL || observation.code!==pdma_rtl_DmaControlLayout::FATAL_CODE_INTERNAL)
            `uvm_fatal("DEVICE_IRQ_CAUSE","Unexpected device fatal reason")
        if(env.device.driver.fatal_irqs_serviced!=1 || env.control.fatal_irq!==0)
            `uvm_fatal("DEVICE_IRQ_SERVICE","Fatal handler must observe cause and disable its own IRQ")
        failed.channel.read_reg(failed.channel.registers.event_block.producer_reg,producer);
        if(platform.injected==0 || producer!==0 || failed.job.read_fence(env.memory)!==0)
            `uvm_fatal("DEVICE_FATAL_EFFECT","Missing fault injection or an unexpected event/Fence publication")
        platform.fault_enabled=0; env.device.driver.request_reset(); failed.cancel(1);
        failed.open(settings()); failed.submit(); failed.expect_fence(); failed.close(); cases++;
    endtask
endclass

class pdma_copy_read_protocol_error_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_copy_read_protocol_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task arm(pdma_task_flow failed);
        failed.open(settings(16));
        inject(0,2'b10,failed.job.source_address);
    endtask
endclass

class pdma_copy_write_protocol_error_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_copy_write_protocol_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task arm(pdma_task_flow failed);
        failed.open(settings(16));
        inject(1,2'b10,failed.job.dest_address);
    endtask
endclass

class pdma_word_protocol_error_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_word_protocol_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task arm(pdma_task_flow failed);
        pdma_pattern_task job=new;
        job.opcode=COMMANDHEADER_OPCODE_WRITE;
        job.width=4; job.length=4; job.payload_alignment=4;
        failed.open(job);
        inject(1,2'b10,job.dest_address);
    endtask
endclass

class pdma_event_protocol_error_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_event_protocol_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task arm(pdma_task_flow failed);
        failed.open(unavailable_command());
        inject(1,2'b10,failed.channel.event_address);
    endtask
endclass

class pdma_invalid_event_geometry_test extends pdma_base_test;
    `uvm_component_utils(pdma_invalid_event_geometry_test)
    typedef enum {Empty, NonPowerOfTwo, HighCapacityBit, Misaligned, EndOverflow} invalid_geometry;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        invalid_geometry geometry;
        super.build_phase(phase);
        expected_cases=geometry.num()*platform.channel_count;
    endfunction
    virtual task run_scenario();
        foreach(env.device.channels[i]) begin
            pdma_channel ch=env.device.driver.channels[i];
            invalid_geometry geometry=geometry.first();
            ch.reset();
            do begin
                pdma_task_flow flow_=env.device.task_flow(i);
                pdma_task job=unavailable_command();
                longint unsigned base=ch.event_address;
                int unsigned capacity=platform.event_capacity;
                uvm_reg_data_t observed;
                case(geometry)
                    Empty: capacity=0;
                    NonPowerOfTwo: capacity=3;
                    HighCapacityBit: capacity=32'h8000_0000;
                    Misaligned: base++;
                    EndOverflow: base=64'd0-EVENT_ALIGNMENT;
                endcase
                ch.configure(base,capacity); flow_.open(job);
                ch.read_reg(ch.registers.event_block.base_reg,observed);
                if(observed!==base) `uvm_fatal("EVENT_GEOMETRY",geometry.name())
                ch.read_reg(ch.registers.event_block.capacity_reg,observed);
                if(observed!==capacity) `uvm_fatal("EVENT_GEOMETRY",geometry.name())
                for(int b=0;b<platform.event_capacity*EVENT_SIZE;b++)
                    env.memory.write_byte(ch.event_address+b,8'ha5);
                flow_.submit(); flow_.expect_fatal(pdma_rtl_ChannelRecoveryLayout::FATAL_CODE_EVENTCONFIGURATION);
                ch.read_reg(ch.registers.event_block.producer_reg,observed);
                if(observed!==0 || job.read_fence(env.memory)!==0)
                    `uvm_fatal("EVENT_GEOMETRY","Invalid event ring advanced or allowed a successor Fence")
                for(int b=0;b<platform.event_capacity*EVENT_SIZE;b++)
                    if(env.memory.read_byte(ch.event_address+b)!==8'ha5)
                        `uvm_fatal("EVENT_GEOMETRY","DMA overwrote the event backing")
                ch.reset(); flow_.close(); cases++;
                geometry=geometry.next();
            end while(geometry!=geometry.first());
        end
    endtask
endclass
