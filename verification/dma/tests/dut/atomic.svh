// The memory responder is independent of these descriptor-level expectations.
class pdma_atomic_task extends pdma_task;
    int unsigned operation;
    bit [63:0] value, compare_value, initial_word, expected_word;
    function void select_width(bit wide,bit upper);
        length=wide ? 8 : 4; payload_alignment=2*length;
        dest_lane=upper ? length : 0;
    endfunction
    function bit supported();
        return length==8 ? `PDMA_ATOMIC64 : `PDMA_ATOMIC32;
    endfunction
    function new(string name="atomic_task");
        super.new(name);
        opcode=COMMANDHEADER_OPCODE_ATOMIC; length=4; payload_alignment=8;
    endfunction
    virtual task allocate(jvs_memory_allocator allocator,pdma_memory memory);
        allocate_destination(allocator,memory);
        if(opcode==COMMANDHEADER_OPCODE_SEMAPHORE)
            memory.permit(dest_buffer.allocation.get_s_addr(),dest_address,length,dest_context,0,channel_id);
        foreach(expected[i]) begin
            expected[i]=expected_word[i*8+:8];
            initial_data[i]=initial_word[i*8+:8];
            memory.write_byte(dest_address+i,initial_data[i]);
        end
    endtask
    virtual function Command_t command_record();
        CommandHeader_t header='0;
        WordTarget_t target='0;
        CommandHeader_set_opcode(header,opcode);
        WordTarget_set_width(target,length==8 ? WORDTARGET_WIDTH_BITS64 : WORDTARGET_WIDTH_BITS32);
        WordTarget_set_address(target,dest_address); WordTarget_set_context(target,dest_context);
        if(opcode==COMMANDHEADER_OPCODE_SEMAPHORE) begin
            SemaphoreCommand_t s='0;
            SemaphoreCommand_set_header(s,header); SemaphoreCommand_set_id(s,id);
            SemaphoreCommand_set_target(s,target); SemaphoreCommand_set_operation(s,operation);
            return Command_t'(s);
        end else begin
            AtomicCommand_t a='0;
            bit [127:0] operands=operation==ATOMICCOMMAND_OPERATION_COMPAREEXCHANGE ?
                {value,compare_value} : {64'd0,value};
            AtomicCommand_set_header(a,header); AtomicCommand_set_id(a,id);
            AtomicCommand_set_target(a,target); AtomicCommand_set_order(a,id%4);
            AtomicCommand_set_operation(a,operation); AtomicCommand_set_operands(a,operands);
            return Command_t'(a);
        end
    endfunction
endclass

class pdma_semaphore_fault_resume_test extends pdma_base_test;
    `uvm_component_utils(pdma_semaphore_fault_resume_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        expected_cases=2*platform.channel_count;
        for(int width=0;width<2;width++) foreach(env.device.channels[i]) begin
            pdma_task_flow flow_=env.device.task_flow(i);
            pdma_atomic_task job=new;
            bit [63:0] repaired={$urandom,$urandom_range('h7fff_ffff)};
            job.opcode=COMMANDHEADER_OPCODE_SEMAPHORE;
            job.operation=SEMAPHORECOMMAND_OPERATION_SIGNAL;
            job.dest_context=$urandom;
            job.select_width(width!=0,i%2);
            job.initial_word=repaired+2;
            job.expected_word=repaired+1;
            job.expect_payload_unchanged=!job.supported();
            flow_.open(job);
            inject(1,1,job.dest_address);
            flow_.submit();
            if(job.supported()) begin
                flow_.expect_fault();
                foreach(job.initial_data[j]) begin
                    if(env.memory.read_byte(job.dest_address+j)!==job.initial_data[j])
                        `uvm_fatal("ATOMIC_FAULT_EFFECT","Faulting Semaphore CAS changed memory")
                    env.memory.write_byte(job.dest_address+j,repaired[8*j+:8]);
                end
                platform.fault_enabled=0;
                flow_.channel.resume_task();
                flow_.expect_fence();
            end else begin
                flow_.expect_error(EVENT_CODE_UNSUPPORTED);
                platform.fault_enabled=0;
                flow_.channel.reset();
            end
            flow_.close(); cases++;
        end
    endtask
endclass

class pdma_atomic_word_test extends pdma_base_test;
    `uvm_component_utils(pdma_atomic_word_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        expected_cases=2*11*platform.channel_count;
        for(int width=0;width<2;width++) for(int c=0;c<platform.channel_count;c++) for(int i=0;i<11;i++) begin
            pdma_task_flow flow_=env.device.task_flow(c);
            pdma_atomic_task job=new;
            job.dest_context=$urandom;
            job.select_width(width!=0,i%2);
            job.initial_word={$urandom,$urandom};
            job.value={$urandom,$urandom};
            if(i<8) begin
                job.operation=(i==7) ? ATOMICCOMMAND_OPERATION_COMPAREEXCHANGE : i;
                job.compare_value=i==7 ? ~job.initial_word : job.initial_word;
                case(job.operation)
                    ATOMICCOMMAND_OPERATION_ADD: job.expected_word=job.initial_word+job.value;
                    ATOMICCOMMAND_OPERATION_SUBTRACT: job.expected_word=job.initial_word-job.value;
                    ATOMICCOMMAND_OPERATION_AND: job.expected_word=job.initial_word&job.value;
                    ATOMICCOMMAND_OPERATION_OR: job.expected_word=job.initial_word|job.value;
                    ATOMICCOMMAND_OPERATION_XOR: job.expected_word=job.initial_word^job.value;
                    ATOMICCOMMAND_OPERATION_EXCHANGE: job.expected_word=job.value;
                    default: job.expected_word=i==7 ? job.initial_word : job.value;
                endcase
            end else begin
                job.opcode=COMMANDHEADER_OPCODE_SEMAPHORE;
                job.operation=(i==9) ? SEMAPHORECOMMAND_OPERATION_WAIT : SEMAPHORECOMMAND_OPERATION_SIGNAL;
                job.initial_word=i==10 ? '1 : (width ? 64'h0000_0001_ffff_ffff : 1);
                job.expected_word=i==9 ? job.initial_word-1 : job.initial_word+1;
            end
            job.expect_payload_unchanged=!job.supported() || i==10;
            flow_.open(job); flow_.submit();
            if(!job.supported() || i==10) begin
                flow_.expect_error(job.supported() ? EVENT_CODE_ARITHMETICOVERFLOW : EVENT_CODE_UNSUPPORTED);
                flow_.channel.reset();
            end else flow_.expect_fence();
            flow_.close(); cases++;
        end
    endtask
endclass

class pdma_semaphore_dependency_test extends pdma_base_test;
    `uvm_component_utils(pdma_semaphore_dependency_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        pdma_read_witness probe=new;
        svt_axi_port_monitor monitor_=env.memory_bus.slave[0].monitor;
        expected_cases=2*platform.channel_count;
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::add(monitor_,probe);
        for(int width=0;width<2;width++) foreach(env.device.channels[owner]) begin
            pdma_task_flow waiter=env.device.task_flow(owner);
            pdma_atomic_task job=new;
            job.opcode=COMMANDHEADER_OPCODE_SEMAPHORE;
            job.operation=SEMAPHORECOMMAND_OPERATION_WAIT;
            job.select_width(width!=0,owner%2);
            job.dest_context=$urandom;
            job.initial_word=0; job.expected_word=1;
            job.expect_payload_unchanged=!job.supported();
            waiter.open(job);
            probe.address=job.dest_address; probe.observed=0;
            waiter.submit();
            if(job.supported()) begin
                wait(probe.observed);
                if(platform.channel_count>1) begin
                    pdma_task_flow peer=env.device.task_flow((owner+1)%platform.channel_count);
                    peer.open(settings()); peer.submit(); peer.expect_fence(); peer.close();
                end
                if(job.read_fence(env.memory)!==0 || env.memory.read_byte(job.dest_address)!==0)
                    `uvm_fatal("SEMAPHORE_ZERO","Unsatisfied Wait consumed a token or retired its successor")
                // The other bytes already contain zero. Publish two tokens in
                // one byte write; the waiter must consume exactly one.
                env.memory.write_byte(job.dest_address,2);
                waiter.expect_fence();
            end else begin
                waiter.expect_error(EVENT_CODE_UNSUPPORTED);
                if(probe.observed) `uvm_fatal("SEMAPHORE_ACCESS","Disabled width accessed its operand")
                waiter.channel.reset();
            end
            waiter.close(); cases++;
        end
        uvm_callbacks#(svt_axi_port_monitor,svt_axi_port_monitor_callback)::delete(monitor_,probe);
    endtask
endclass
