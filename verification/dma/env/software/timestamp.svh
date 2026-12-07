function automatic Command_t timestamp_record(longint unsigned id,addr,bit [31:0] selector);
    CommandHeader_t header='0;
    TimestampCommand_t cmd='0;
    CommandHeader_set_opcode(header,COMMANDHEADER_OPCODE_TIMESTAMP);
    TimestampCommand_set_header(cmd,header); TimestampCommand_set_id(cmd,id);
    TimestampCommand_set_address(cmd,addr); TimestampCommand_set_context(cmd,selector);
    return Command_t'(cmd);
endfunction

class pdma_timestamp_task extends pdma_task;
    function new();
        super.new("timestamp_task");
        opcode=COMMANDHEADER_OPCODE_TIMESTAMP; payload_alignment=8; length=8;
    endfunction
    virtual function Command_t command_record();
        return timestamp_record(id,dest_address,dest_context);
    endfunction
endclass
