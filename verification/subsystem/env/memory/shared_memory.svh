// RV32 memory operations are atomic for aligned words. Byte writes never
// perform a read/modify/write on a neighbouring queue field.
import "DPI-C" function longint unsigned pdma_mem_read(input longint unsigned addr, input int unsigned width, hart);
import "DPI-C" function int pdma_mem_write(input longint unsigned addr, input int unsigned width, value, hart);

function automatic int unsigned mapped_read(longint unsigned addr, int unsigned width, bit hart=0);
    longint unsigned value=pdma_mem_read(addr,width,hart);
    if(value[32]!==1) $fatal(1,"Invalid mapped read at %h (%0d bytes)",addr,width);
    return value[31:0];
endfunction
function automatic void mapped_write(longint unsigned addr, int unsigned width, logic[31:0] value, bit hart=0);
    if($isunknown(value) || !pdma_mem_write(addr,width,value,hart))
        $fatal(1,"Invalid mapped write at %h (%0d bytes)",addr,width);
endfunction

// The AXI responder calls these virtual methods directly. Only strobed
// lanes are written. The VIP has no second copy of the payload.
class pf_backing extends svt_mem;
    localparam int LANES=pdma_configuration::MEMORY_BEAT_BYTES;
    int unsigned reads, writes;
    function new();
        // The responder decodes the whole AXI bus. Each DPI transfer
        // checks the PF aperture, which never maps the hart's RAM.
        super.new("PF","AMBA3",pdma_configuration::MEMORY_DATA_BITS,0,0,64'hffff_ffff_ffff_ffff);
    endfunction
    local function longint unsigned beat(bit [`SVT_MEM_MAX_ADDR_WIDTH-1:0] addr);
        return addr-addr%LANES;
    endfunction
    virtual function logic [`SVT_MEM_MAX_DATA_WIDTH-1:0] read(
            bit [`SVT_MEM_MAX_ADDR_WIDTH-1:0] addr,int set_lock=-1);
        longint unsigned base=beat(addr);
        read='0;
        for(int i=0;i<LANES;i+=4) read[8*i+:32]=mapped_read(base+i,4);
        reads++;
    endfunction
    virtual function bit write(bit [`SVT_MEM_MAX_ADDR_WIDTH-1:0] addr=0,
            bit [`SVT_MEM_MAX_DATA_WIDTH-1:0] data=0,
            bit [`SVT_MEM_MAX_DATA_WIDTH/8-1:0] byteen=~0,int set_lock=-1);
        longint unsigned base=beat(addr);
        for(int i=0;i<LANES;i+=4) begin
            if(&byteen[i+:4]) mapped_write(base+i,4,data[i*8+:32]);
            else for(int j=i;j<i+4;j++) if(byteen[j]) mapped_write(base+j,1,data[j*8+:8]);
        end
        writes++;
        return 1;
    endfunction
endclass

class shared_pf extends pdma_memory;
    function new(string name); super.new(name); endfunction
    virtual function MEM_INT read_int(input bit[63:0] addr);
        return mapped_read(addr,4);
    endfunction
    virtual function void write_int(input bit[63:0] addr,input MEM_INT data);
        mapped_write(addr,4,data);
    endfunction
    virtual function MEM_BYTE read_byte(input bit[63:0] addr);
        return mapped_read(addr,1);
    endfunction
    virtual function void write_byte(input bit[63:0] addr,input MEM_BYTE data);
        mapped_write(addr,1,data);
    endfunction
endclass
