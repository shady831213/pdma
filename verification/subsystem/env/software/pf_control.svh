// PF software owns the descriptor and its three independent buffers. Only
// this peer publishes commands and consumes responses and events.
class pf_control;
    localparam int CAPACITY=2;
    local jvs_memory_model memory;
    local jvs_memory_allocator allocator;
    local jvs_memory_acc_block queue_block, commands, responses, events;
    local virtual subsystem_bus bus;
    local int unsigned sent, received;
    local bit [63:0] descriptor;

    function new(virtual subsystem_bus bus, jvs_memory_model memory, jvs_memory_allocator allocator);
        this.bus=bus;
        this.memory=memory;
        this.allocator=allocator;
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
        if(queue_block==null || commands==null || responses==null || events==null)
            `uvm_fatal("PF_HEAP","Cannot allocate control rings")
        descriptor=queue_block.get_s_addr();
        ControlQueue_set_command(queue,ring(commands,CAPACITY));
        ControlQueue_set_response(queue,ring(responses,1));
        ControlQueue_set_event(queue,ring(events,1));
        for(int i=0;i<CONTROLQUEUE_SIZE;i++) memory.write_byte(descriptor+i,queue[8*i+:8]);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET,descriptor[31:0],data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_BOOTSTRAP_OFFSET+4,descriptor[63:32],data);
        bus.transfer(bus.pf,1,CONTROL+CONFIG_ENABLE_OFFSET,1,data);
    endtask

    function int unsigned events_produced();
        return memory.read_int(descriptor+CONTROLQUEUE_EVENT_OFFSET+CONTROLRINGSTATE_PRODUCER_OFFSET);
    endfunction

    task read_event_error(output logic [31:0] status);
        bus.transfer(bus.pf,0,CONTROL+NOTIFICATION_EVENT_ERROR_OFFSET,0,status);
    endtask

    function ControlEvent_t peek_event();
        ControlEvent_t entry;
        longint unsigned state=descriptor+CONTROLQUEUE_EVENT_OFFSET;
        if(events_produced()!=memory.read_int(state+CONTROLRINGSTATE_CONSUMER_OFFSET)+1)
            `uvm_fatal("PF","No outstanding PF event")
        for(int i=0;i<CONTROLEVENT_SIZE;i++)
            entry[8*i+:8]=memory.read_byte(events.get_s_addr()+i);
        return entry;
    endfunction

    // Check the producer status before trusting the shared entry. One slot.
    task consume_event(output ControlEvent_t entry);
        logic [31:0] status;
        read_event_error(status);
        if(status!==NOTIFICATION_EVENT_ERROR_CODE_NONE)
            `uvm_fatal("PF","Cannot consume incomplete event history")
        entry=peek_event();
        memory.write_int(descriptor+CONTROLQUEUE_EVENT_OFFSET+CONTROLRINGSTATE_CONSUMER_OFFSET,
                         events_produced());
    endtask

    // Only while the producer is stopped after an event delivery failure.
    function void repair_events();
        longint unsigned state=descriptor+CONTROLQUEUE_EVENT_OFFSET;
        memory.write_int(state+CONTROLRINGSTATE_CONSUMER_OFFSET,0);
        memory.write_int(state+CONTROLRINGSTATE_PRODUCER_OFFSET,0);
    endfunction

    function int unsigned consumed();
        return memory.read_int(descriptor+CONTROLQUEUE_COMMAND_OFFSET+CONTROLRINGSTATE_CONSUMER_OFFSET);
    endfunction
    function int unsigned produced();
        return memory.read_int(descriptor+CONTROLQUEUE_RESPONSE_OFFSET+CONTROLRINGSTATE_PRODUCER_OFFSET);
    endfunction
    function ControlRequest_t request(longint unsigned id,int unsigned target=0);
        ControlRequest_t entry='0;
        ControlRequest_set_opcode(entry,CONTROLREQUEST_OPCODE_ACQUIRECHANNEL);
        ControlRequest_set_function(entry,target);
        ControlRequest_set_id(entry,id);
        ControlRequest_set_context(entry,~id[31:0]);
        return entry;
    endfunction
    // A producer may fill a free slot by CPU or DMA. Only PF software
    // publishes the cursor, after the writer has finished.
    function longint unsigned next_request();
        if(sent-consumed()>=CAPACITY) `uvm_fatal("PF","Command ring full")
        return commands.get_s_addr()+(sent%CAPACITY)*CONTROLREQUEST_SIZE;
    endfunction
    function longint unsigned current_response();
        if(produced()!=received+1) `uvm_fatal("PF","No single outstanding response")
        return responses.get_s_addr();
    endfunction
    function void publish_request();
        sent++;
        memory.write_int(descriptor+CONTROLQUEUE_COMMAND_OFFSET+CONTROLRINGSTATE_PRODUCER_OFFSET,sent);
    endfunction
    function void submit(longint unsigned id,int unsigned target=0,
                         int unsigned opcode=CONTROLREQUEST_OPCODE_ACQUIRECHANNEL,int unsigned channel=0,
                         int unsigned selector=0,ContextAttributes_t attributes='0);
        ControlRequest_t entry=request(id,target);
        longint unsigned address=next_request();
        ControlRequest_set_opcode(entry,opcode);
        ControlRequest_set_channel(entry,channel);
        if(opcode inside {CONTROLREQUEST_OPCODE_CREATECONTEXT,CONTROLREQUEST_OPCODE_DRAINCONTEXT,
                         CONTROLREQUEST_OPCODE_ABORTCONTEXT,CONTROLREQUEST_OPCODE_DESTROYCONTEXT}) begin
            ControlRequest_set_context(entry,selector);
            ControlRequest_set_attributes(entry,attributes);
        end
        for(int i=0;i<CONTROLREQUEST_SIZE;i++) memory.write_byte(address+i,entry[8*i+:8]);
        publish_request();
    endfunction
    task notify_firmware();
        logic [31:0] data;
        bus.transfer(bus.pf,1,CONTROL+REQUEST_OFFSET,1,data);
    endtask
    // Firmware can already be servicing the ring when the PF posts its
    // request. Either pulse may precede the PF's return from the MMIO write.
    task wait_response();
        int unsigned next=received+1;
        wait(bus.response_pulses>=2*next);
        if(bus.response_pulses!=2*next || consumed()!=next || produced()!=next)
            `uvm_fatal("PF","Consumption and response doorbells disagree with the ring cursors")
    endtask
    function ControlResponse_t peek();
        ControlResponse_t entry;
        longint unsigned address=current_response();
        for(int i=0;i<CONTROLRESPONSE_SIZE;i++)
            entry[8*i+:8]=memory.read_byte(address+i);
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
