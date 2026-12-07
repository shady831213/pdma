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
