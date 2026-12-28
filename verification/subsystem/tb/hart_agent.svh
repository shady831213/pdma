// No call from the simulator waits for the peer. The address and data are
// integer values, never simulator pointers. Only the driver dequeues requests.
import "DPI-C" function int pdma_link_start();
import "DPI-C" function longint unsigned pdma_link_poll();
import "DPI-C" function int unsigned pdma_link_data();
import "DPI-C" function int pdma_link_post(input int unsigned kind, value);

typedef struct packed {
    bit writing;
    logic [31:0] address, data;
} hart_access;

class hart_agent extends uvm_component;
    `uvm_component_utils(hart_agent)
    localparam int unsigned READ=1, WRITE=2, SLEEPING=3, STOPPED=4;
    localparam int unsigned REPLY=1, INTERRUPT=2, STOP=3;
    virtual subsystem_bus bus;
    jvs_memory_model memory;
    uvm_analysis_port #(hart_access) accesses;
    int unsigned sleeps, requests;
    bit started, stopped;

    function new(string name, uvm_component parent);
        super.new(name,parent);
        accesses=new("accesses",this);
    endfunction

    function void start();
        if (!pdma_link_start()) `uvm_fatal("LINK","Cannot start hart bridge")
        started=1;
    endfunction

    local function void post(int unsigned kind, logic[31:0] value=0);
        if ($isunknown(value) || !pdma_link_post(kind,value))
            `uvm_fatal("LINK","Unknown data, full queue or disconnected hart")
    endfunction

    task finish_at_wfi();
        post(STOP);
        wait(stopped);
    endtask

    local task transfer(bit writing, logic[31:0] address);
        logic[31:0] payload=writing ? pdma_link_data() : 0;
        logic[31:0] result=0;
        hart_access item;
        if(address[1:0]!=0) `uvm_fatal("ISS","Unaligned request")
        if(address>=HOST && address<HOST+HOST_BYTES) begin
            if (bus.control_enabled!==1 || bus.address_space!==0 || bus.pasid!==0)
                `uvm_fatal("ISS","Host access outside enabled PF default mapping")
            if(writing) memory.write_int(address,payload);
            else result=memory.read_int(address);
        end else if(address>=MANAGEMENT && address<MANAGEMENT+'h3000)
            bus.transfer(bus.firmware,writing,address-MANAGEMENT,payload,result);
        else if(address>=ADMIN && address<MANAGEMENT)
            bus.transfer(bus.admin,writing,address-ADMIN,payload,result);
        else `uvm_fatal("ISS","Unmapped hart address")
        item='{writing,address,writing ? payload : result};
        accesses.write(item);
        post(REPLY,result);
    endtask

    local task drive_requests();
        longint unsigned message;
        while (!stopped) begin
            @(negedge bus.clk);
            message=pdma_link_poll();
            case(message[63:32])
                0: continue;
                READ,WRITE: transfer(message[63:32]==WRITE,message[31:0]);
                SLEEPING: sleeps++;
                STOPPED: stopped=1;
                default: `uvm_fatal("LINK","Failed ISS link")
            endcase
        end
    endtask

    local task sample_interrupts();
        while(!stopped) begin
            @(posedge bus.clk);
            if ($isunknown(bus.request_irq)) `uvm_fatal("IRQ","Unknown request level")
            if (bus.request_irq) begin
                requests++;
                post(INTERRUPT);
            end
        end
    endtask

    task main_phase(uvm_phase phase);
        wait(started);
        fork
            drive_requests();
            sample_interrupts();
        join
    endtask
endclass
