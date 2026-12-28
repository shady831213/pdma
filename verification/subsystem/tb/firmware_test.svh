virtual class firmware_test extends management_test;
    hart_agent cpu;
    jvs_memory_aa_model memory;
    uvm_analysis_imp #(hart_access,firmware_test) observer;
    local bit discovered, reported;
    local bit [CHANNELS-1:0] closed;
    function new(string name,uvm_component parent);
        super.new(name,parent);
    endfunction
    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        memory=new("host_memory");
        cpu=hart_agent::type_id::create("cpu",this);
        cpu.bus=bus;
        cpu.memory=memory;
        observer=new("observer",this);
    endfunction
    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        cpu.accesses.connect(observer);
    endfunction

    // Inspect completed instructions independently of address routing.
    function void write(hart_access item);
        if (reported) return;
        if (!item.writing && item.address==ADMIN+pdma_rtl_DmaDiscoveryLayout::CHANNEL_NUM_OFFSET) begin
            if(item.data!==CHANNELS) `uvm_fatal("DMA","Discovery mismatch")
            discovered=1;
        end
        if (!item.writing) return;
        for(int i=0;i<CHANNELS;i++)
            if(item.address==MANAGEMENT+window(i)+CONTROL_OPEN_OFFSET && item.data==0 && discovered)
                closed[i]=1;
        if(item.address==MANAGEMENT+BOOT_OFFSET) begin
            if(!discovered || !(&closed) || item.data!==READY || {bus.opened,bus.gate}!=='0)
                `uvm_fatal("BOOT","Ready without completed discovery and window initialization")
            reported=1;
        end
    endfunction

    task boot_hart();
        word_t data;
        check_permissions();
        cpu.start();
        do begin
            bus.transfer(bus.pf,0,BOOT_OFFSET,0,data);
            if(data!==BOOT_RESET && data!==READY) `uvm_fatal("BOOT","Invalid boot transition")
        end while(data!=READY);
        wait(cpu.sleeps==1);
        if(!reported || cpu.requests!=0) `uvm_fatal("BOOT","Missing boot report or spurious wake")
        // A quiet socket must not stop the PF or the simulation clock.
        repeat(64) @(posedge bus.clk);
        expect_boot(READY);
        for(int i=0;i<CHANNELS;i++) begin
            bus.transfer(bus.pf,0,window(i)+STATUS_READY_OFFSET,0,data);
            if(data!==0) `uvm_fatal("BOOT","Ready granted an application window")
        end
    endtask
endclass
