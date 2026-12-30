// Private VIP address format. The upper word captures the resolved Function
// and address space at Ax handshake, even for W-first or delayed responses.
class function_backing extends svt_mem;
    typedef bit[21:0] space_t;
    local pdma_memory spaces[space_t];

    function new(pdma_memory pf, pdma_memory vf);
        super.new("functions","AMBA3",pdma_configuration::MEMORY_DATA_BITS,0,0,64'hffff_ffff_ffff_ffff);
        spaces[0]=pf;
        spaces[1]=vf;
    endfunction

    function pdma_memory map_pasid(bit requester,bit[19:0] pasid);
        space_t key={1'b1,pasid,requester};
        pdma_memory space=new("pasid");
        if(spaces.exists(key)) `uvm_fatal("MEMORY","Duplicate PASID mapping")
        space.backing=new("PASID","AMBA3",pdma_configuration::MEMORY_DATA_BITS,0,0,64'hffff_ffff);
        spaces[key]=space;
        return space;
    endfunction

    // Select errors in the same space as the driver. A bare IOVA can
    // silently fault a different Function when both use the same address.
    function bit[63:0] vip_address(pdma_memory space,longint unsigned iova);
        if(iova[63:32]!=0 || space==null) `uvm_fatal("FUNCTION","Invalid reference-board address")
        foreach(spaces[key]) if(spaces[key]==space) return {10'b0,key,iova[31:0]};
        `uvm_fatal("FUNCTION","No mapped space for injected response")
        return '0;
    endfunction

    function pdma_memory resolve(bit[63:0] address);
        space_t key=address[53:32];
        if(address[63:54]!=0 || !spaces.exists(key))
            `uvm_fatal("FUNCTION","Unmapped memory address space")
        return spaces[key];
    endfunction

    virtual function logic [`SVT_MEM_MAX_DATA_WIDTH-1:0] read(
            bit [`SVT_MEM_MAX_ADDR_WIDTH-1:0] addr,int set_lock=-1);
        pdma_memory space;
        if(addr[63]) return '0;
        space=resolve(addr);
        return space.backing.read(addr[31:0],set_lock);
    endfunction

    virtual function bit write(bit [`SVT_MEM_MAX_ADDR_WIDTH-1:0] addr=0,
            bit [`SVT_MEM_MAX_DATA_WIDTH-1:0] data=0,
            bit [`SVT_MEM_MAX_DATA_WIDTH/8-1:0] byteen=~0,int set_lock=-1);
        pdma_memory space;
        if(addr[63]) return 1; // Error sink consumes W without a backing write.
        space=resolve(addr);
        return space.backing.write(addr[31:0],data,byteen,set_lock);
    endfunction
endclass

// The driver records expected ranges by (Function, channel, selector).
// Even a deliberately denied request must match an intended transfer.
class function_memory extends pdma_memory;
    function_backing target;
    local pdma_memory drivers[2];
    function new(pdma_memory pf,pdma_memory vf);
        super.new("platform_memory");
        drivers='{pf,vf};
        target=new(pf,vf);
        backing=target;
    endfunction

    virtual function bit denied(bit[63:0] address);
        return address[63];
    endfunction

    virtual function void assert_access(bit[63:0] address,size,bit[31:0] selector,bit writing,int unsigned channel=0);
        drivers[address[32]].assert_access(address[31:0],size,selector,writing,channel);
    endfunction
endclass
