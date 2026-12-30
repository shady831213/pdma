// The platform uses the upper word of its private target address for
// Function and the lower word for the board IOVA. Each VIP transaction
// retains that translation, even when W precedes AW or B is delayed.
class function_backing extends svt_mem;
    local pdma_memory spaces[2];

    function new(pdma_memory pf, pdma_memory vf);
        super.new("functions","AMBA3",pdma_configuration::MEMORY_DATA_BITS,0,0,64'hffff_ffff_ffff_ffff);
        spaces='{pf,vf};
    endfunction

    function pdma_memory resolve(bit[63:0] address);
        if(address[63:32]>=$size(spaces))
            `uvm_fatal("FUNCTION","Unmapped memory Function")
        return spaces[address[63:32]];
    endfunction

    virtual function logic [`SVT_MEM_MAX_DATA_WIDTH-1:0] read(
            bit [`SVT_MEM_MAX_ADDR_WIDTH-1:0] addr,int set_lock=-1);
        pdma_memory space=resolve(addr);
        return space.backing.read(addr[31:0],set_lock);
    endfunction

    virtual function bit write(bit [`SVT_MEM_MAX_ADDR_WIDTH-1:0] addr=0,
            bit [`SVT_MEM_MAX_DATA_WIDTH-1:0] data=0,
            bit [`SVT_MEM_MAX_DATA_WIDTH/8-1:0] byteen=~0,int set_lock=-1);
        pdma_memory space=resolve(addr);
        return space.backing.write(addr[31:0],data,byteen,set_lock);
    endfunction
endclass

// Check the original byte range against the selected driver's live buffers.
// Sharing an IOVA must never let one Function borrow another's permissions.
class function_memory extends pdma_memory;
    local function_backing target;
    function new(pdma_memory pf,pdma_memory vf);
        super.new("platform_memory");
        target=new(pf,vf);
        backing=target;
    endfunction

    virtual function void assert_access(bit[63:0] address,size,bit[31:0] selector,bit writing,int unsigned channel=0);
        pdma_memory space=target.resolve(address);
        space.assert_access(address[31:0],size,selector,writing,channel);
    endfunction
endclass
