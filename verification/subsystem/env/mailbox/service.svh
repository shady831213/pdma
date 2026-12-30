// vhost dispatches mb_call here from pdma_mailbox_poll. Return pending
// immediately while clocks and the independent IRQ bridge keep advancing.
import "DPI-C" context function int pdma_mailbox_poll();
export "DPI-C" function mb_sv_call;
export "DPI-C" task mb_step;
task mb_step();
    @(posedge admin_clk);
endtask

int unsigned calls;
longint unsigned cycle,deadline;
always @(posedge admin_clk) cycle++;

function automatic int unsigned mb_sv_call(input string channel, method,
        input int unsigned count, input int unsigned args[19], output int unsigned status);
    if(channel!="core0" || method!="check_stack" || count!=3 || args[1]!=calls ||
       mapped_read(args[0],4,1)!==('h6192_8400 ^ calls))
        $fatal(1,"Bad guest arguments in RPC %0d",calls);
    if(deadline==0) deadline=cycle+64;
    if(calls==0) begin
        if(mapped_read(args[2],4,1)!=1) $fatal(1,"ISR ran before RPC returned");
        bus.rpc_waiting=1;
    end else if(mapped_read(args[2],4,1)!=2) $fatal(1,"Missing deferred ISR");
    if(cycle<deadline || bus.delivered!=2) begin
        status=1;
        return 0;
    end
    deadline=0;
    mapped_write(args[0],4,('habcd_8000 | calls) ^ $test$plusargs("BAD_RPC"),1);
    status=0;
    calls++;
    return 'hffa0_0000 | (calls-1);
endfunction

initial if($test$plusargs("UVM_TESTNAME=mailbox_test")) begin
    int result=0;
    wait(bus.delivered!=0);
    while(result==0) begin
        result=pdma_mailbox_poll();
        repeat(4) @(posedge admin_clk);
    end
    if(result!=1 || calls!=8) $fatal(1,"Mailbox failed after %0d RPCs",calls);
    $display("PDMA_RPC_OK calls=%0d delivered=%0d",calls,bus.delivered);
    bus.rpc_done=1;
end
