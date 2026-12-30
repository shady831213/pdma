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
    localparam int unsigned READ=1, WRITE=2, SLEEPING=3, STOPPED=4, DELIVERED=5;
    localparam int unsigned REPLY=1, INTERRUPT=2, STOP=3;
    localparam int unsigned REQUEST_PIN=1, FATAL_PIN=2;
    virtual subsystem_bus bus;
    uvm_analysis_port #(hart_access) accesses;
    int unsigned sleeps, requests, fatal_deliveries;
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
        if(address>=MANAGEMENT && address<MANAGEMENT+'h4000)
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
            @(negedge bus.admin_clk);
            message=pdma_link_poll();
            case(message[63:32])
                0: continue;
                READ,WRITE: transfer(message[63:32]==WRITE,message[31:0]);
                DELIVERED: case(message[31:0])
                    REQUEST_PIN: bus.delivered++;
                    FATAL_PIN: fatal_deliveries++;
                    default: `uvm_fatal("IRQ","Unknown PLIC input")
                endcase
                SLEEPING: sleeps++;
                STOPPED: stopped=1;
                default: `uvm_fatal("LINK","Failed ISS link")
            endcase
        end
    endtask

    local task sample_requests();
        while(!stopped) begin
            @(posedge bus.admin_clk);
            if ($isunknown(bus.request_irq)) `uvm_fatal("IRQ","Unknown request interrupt")
            if (bus.request_irq) begin
                requests++;
                post(INTERRUPT,REQUEST_PIN);
            end
        end
    endtask

    local task sample_fatal();
        // This ISS has pending-bit sources. Present the sticky DMA line
        // once per assertion. Firmware masks it before completing the claim.
        bit fatal_asserted;
        while(!stopped) begin
            @(posedge bus.core_clk);
            if ($isunknown(bus.fatal_irq)) `uvm_fatal("IRQ","Unknown fatal interrupt")
            if(bus.fatal_irq && !fatal_asserted) post(INTERRUPT,FATAL_PIN);
            fatal_asserted=bus.fatal_irq;
        end
    endtask

    task main_phase(uvm_phase phase);
        wait(started);
        fork
            drive_requests();
            sample_requests();
            sample_fatal();
        join
    endtask
endclass
