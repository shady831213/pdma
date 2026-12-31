// The reference board fixes the accessible PF aperture when the ELF is
// linked. A scenario chooses the allocator's subset of that aperture.
class subsystem_configuration extends pdma_configuration;
    localparam int unsigned PAGE_BYTES=4096;
    local longint unsigned pf_base, pf_size;
    int unsigned minimum_heap_bytes=1;

    function new();
        super.new("subsystem");
        if (!$value$plusargs("pf_base=%h",pf_base) || !$value$plusargs("pf_size=%h",pf_size))
            `uvm_fatal("BOARD","Missing PF aperture from the simulation supervisor")
        heap_base=pf_base;
        heap_size=pf_size;
        memory_outstanding=8;
        irq_timeout_ns=100000;
    endfunction

    function void resume_writes();
        hold_write=0;
        foreach(held[i]) held[i].suspend_response=0;
        held.delete();
    endfunction

    function void randomize_heap();
        // Choose whole pages. JarvisUK independently randomizes each live
        // allocation inside the selected range with its requested alignment.
        int unsigned pages=pf_size/PAGE_BYTES;
        int unsigned minimum=(minimum_heap_bytes+PAGE_BYTES-1)/PAGE_BYTES;
        int unsigned count;
        if (minimum>pages) `uvm_fatal("HEAP","PF aperture cannot fit scenario")
        count=$urandom_range(pages,minimum);
        heap_base=pf_base+$urandom_range(pages-count,0)*PAGE_BYTES;
        heap_size=count*PAGE_BYTES;
    endfunction

    function void apply_options();
        if ($test$plusargs("random_heap")) randomize_heap();
        else if ($value$plusargs("heap_base=%h",heap_base)) begin
            if (!$value$plusargs("heap_size=%h",heap_size))
                `uvm_fatal("HEAP","Missing heap size")
        end
    endfunction

    function void validate_heap();
        if (heap_size<minimum_heap_bytes || heap_size>pf_size || heap_base<pf_base ||
            heap_base-pf_base>pf_size-heap_size)
            `uvm_fatal("HEAP","Allocator range too small or outside the PF aperture")
        $display("PDMA_PF_HEAP base=%h size=%h",heap_base,heap_size);
    endfunction
endclass
