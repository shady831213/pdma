// PF software owns the descriptor and its three independent buffers. Only
// this peer writes command producer and response consumer after publication.
class pf_control;
    localparam int CAPACITY=2;
    local jvs_memory_model memory;
    local jvs_memory_allocator allocator;
    local jvs_memory_acc_block queue_block, commands, responses, events;
    local virtual subsystem_bus bus;
    local int unsigned sent, received;
    local bit [63:0] descriptor;

    function new(virtual subsystem_bus bus, jvs_memory_model memory);
        jvs_memory_cfg cfg=new("pf");
        this.bus=bus;
        this.memory=memory;
        allocator=new("pf_heap");
        cfg.model=memory;
        cfg.range=new("control");
        cfg.range.configurate(HOST,HOST_BYTES);
        allocator.configurate(cfg);
    endfunction

    local function ControlRingState_t ring(jvs_memory_acc_block block, int unsigned capacity);
        ControlRingState_t state='0;
        ControlRingState_set_base(state,block.get_s_addr());
        ControlRingState_set_capacity(state,capacity);
        return state;
    endfunction

    task publish();
        logic [31:0] data;
        ControlQueue_t queue='0;
        allocator.malloc(queue_block,CONTROLQUEUE_SIZE,ALIGN_DWORD);
        allocator.malloc(commands,CAPACITY*CONTROLREQUEST_SIZE,ALIGN_DWORD);
        // Force response backpressure while a second command is pending.
        allocator.malloc(responses,CONTROLRESPONSE_SIZE,ALIGN_DWORD);
        allocator.malloc(events,CONTROLEVENT_SIZE,ALIGN_DWORD);
        descriptor=queue_block.get_s_addr();
        ControlQueue_set_command(queue,ring(commands,CAPACITY));
        ControlQueue_set_response(queue,ring(responses,1));
        ControlQueue_set_event(queue,ring(events,1));
        for(int i=0;i<CONTROLQUEUE_SIZE;i++) memory.write_byte(descriptor+i,queue[8*i+:8]);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET,descriptor[31:0],data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET+4,descriptor[63:32],data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ENABLE_OFFSET,1,data);
    endtask

    function int unsigned consumed();
        return memory.read_int(descriptor+CONTROLQUEUE_COMMAND_OFFSET+CONTROLRINGSTATE_CONSUMER_OFFSET);
    endfunction
    function int unsigned produced();
        return memory.read_int(descriptor+CONTROLQUEUE_RESPONSE_OFFSET+CONTROLRINGSTATE_PRODUCER_OFFSET);
    endfunction
    function void submit(longint unsigned id, int unsigned target=0);
        ControlRequest_t entry='0;
        longint unsigned address=commands.get_s_addr()+(sent%CAPACITY)*CONTROLREQUEST_SIZE;
        if(sent-consumed()>=CAPACITY) `uvm_fatal("PF","Command ring full")
        ControlRequest_set_opcode(entry,CONTROLREQUEST_OPCODE_ACQUIRECHANNEL);
        ControlRequest_set_function(entry,target);
        ControlRequest_set_id(entry,id);
        ControlRequest_set_context(entry,~id[31:0]);
        for(int i=0;i<CONTROLREQUEST_SIZE;i++) memory.write_byte(address+i,entry[8*i+:8]);
        sent++;
        memory.write_int(descriptor+CONTROLQUEUE_COMMAND_OFFSET+CONTROLRINGSTATE_PRODUCER_OFFSET,sent);
    endfunction
    task notify_firmware();
        logic [31:0] data;
        bus.transfer(bus.pf,1,CONTROL+REQUEST_OFFSET,1,data);
    endtask
    function ControlResponse_t peek();
        ControlResponse_t entry;
        if(produced()!=received+1) `uvm_fatal("PF","No single outstanding response")
        for(int i=0;i<CONTROLRESPONSE_SIZE;i++)
            entry[8*i+:8]=memory.read_byte(responses.get_s_addr()+i);
        return entry;
    endfunction
    function void consume();
        received++;
        memory.write_int(descriptor+CONTROLQUEUE_RESPONSE_OFFSET+CONTROLRINGSTATE_CONSUMER_OFFSET,received);
    endfunction

    // Only after the platform has stopped the CPU and retired this session.
    task release_buffers();
        allocator.free(events);
        allocator.free(responses);
        allocator.free(commands);
        allocator.free(queue_block);
    endtask
endclass
