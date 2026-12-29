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
            env.device.driver.reset_channel(failed.channel); failed.close(); cases++;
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
        platform.fault_enabled=0; env.device.driver.request_reset(); env.device.cancel(failed, 1);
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

// The first response can be malformed while later rows still owe receipts.
// Reset must drain those obligations before the same channel can be reused.
class pdma_copy_live_protocol_error_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_copy_live_protocol_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task arm(pdma_task_flow failed);
        pdma_task job=settings(3*pdma_configuration::COPY_BURST_BYTES);
        job.payload_alignment=pdma_configuration::AXI_BOUNDARY_BYTES;
        failed.open(job);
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

class pdma_read_success_with_fault_reason_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_read_success_with_fault_reason_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    protected bit writing;
    virtual task arm(pdma_task_flow failed);
        failed.open(single_burst_copy());
        platform.inject_okay[writing]=1;
        inject(writing,1,writing ? failed.job.dest_address : failed.job.source_address);
    endtask
endclass

class pdma_write_success_with_fault_reason_test extends pdma_read_success_with_fault_reason_test;
    `uvm_component_utils(pdma_write_success_with_fault_reason_test)
    function new(string name,uvm_component parent); super.new(name,parent); writing=1; endfunction
endclass

class pdma_atomic_return_error_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_atomic_return_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    protected bit [1:0] read_reason=1, write_reason=0;
    virtual task arm(pdma_task_flow failed);
        pdma_atomic_task job=new;
        job.select_width(`PDMA_ATOMIC64,0);
        job.operation=ATOMICCOMMAND_OPERATION_EXCHANGE;
        failed.open(job);
        // R and B carry the same AXI response and independent USER fields.
        platform.atomic_read_reason=read_reason;
        inject(1,write_reason,job.dest_address);
    endtask
    virtual task run_scenario();
        if(`PDMA_ATOMIC32 || `PDMA_ATOMIC64) super.run_scenario();
        else begin
            pdma_task_flow failed=env.device.task_flow();
            arm(failed); failed.submit(); failed.expect_error(EVENT_CODE_UNSUPPORTED);
            if(platform.injected!=0) `uvm_fatal("ATOMIC_CAPABILITY","Unsupported Exchange reached memory")
            env.device.driver.reset_channel(failed.channel); failed.close(); cases++;
        end
    endtask
endclass

// The atomic returns disagree on failure, with ordinary USER on both wires.
class pdma_atomic_split_status_test extends pdma_atomic_return_error_test;
    `uvm_component_utils(pdma_atomic_split_status_test)
    function new(string name,uvm_component parent); super.new(name,parent); read_reason=0; endfunction
    virtual task arm(pdma_task_flow failed);
        super.arm(failed); platform.inject_okay[0]=1;
    endtask
endclass

// Both physical responses say OKAY. Only the R reason claims a page fault.
class pdma_atomic_okay_read_fault_test extends pdma_atomic_return_error_test;
    `uvm_component_utils(pdma_atomic_okay_read_fault_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task arm(pdma_task_flow failed);
        super.arm(failed); platform.inject_okay='1;
    endtask
endclass

class pdma_atomic_read_protocol_error_test extends pdma_atomic_return_error_test;
    `uvm_component_utils(pdma_atomic_read_protocol_error_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); read_reason=2;
    endfunction
endclass

class pdma_atomic_write_protocol_error_test extends pdma_atomic_return_error_test;
    `uvm_component_utils(pdma_atomic_write_protocol_error_test)
    function new(string name,uvm_component parent);
        super.new(name,parent); read_reason=0; write_reason=2;
    endfunction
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
            env.device.driver.reset_channel(ch);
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
                env.device.driver.reset_channel(ch); flow_.close(); cases++;
                geometry=geometry.next();
            end while(geometry!=geometry.first());
        end
    endtask
endclass

// Malformed reason on the first successful R only. A clean RLAST must not
// erase the protocol error already accumulated on the original transaction.
class pdma_read_early_protocol_error_test extends pdma_device_fatal_irq_test;
    `uvm_component_utils(pdma_read_early_protocol_error_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task arm(pdma_task_flow failed);
        localparam int BEAT=pdma_configuration::MEMORY_BEAT_BYTES;
        localparam bit MULTIBEAT=pdma_configuration::COPY_BURST_BEATS>1;
        pdma_task job=settings(MULTIBEAT ? 2*BEAT : BEAT);
        job.payload_alignment=2*BEAT;
        failed.open(job);
        platform.inject_okay[0]=1;
        platform.read_beat_reasons='{1};
        if(MULTIBEAT) platform.read_beat_reasons.push_back(0);
        inject(0,0,job.source_address);
    endtask
endclass
