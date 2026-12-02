// RAL emits whole register accesses. Drive one AXI4-Lite beat when the
// byte enables or the unaligned address are part of the stimulus.
class pdma_register_beat extends svt_axi_master_base_sequence;
    bit writing;
    uvm_reg_addr_t address;
    bit [63:0] data;
    bit [7:0] strobes;
    svt_axi_master_transaction result;
    function new(string name="register_beat"); super.new(name); endfunction
    virtual task body();
        super.body();
        req=svt_axi_master_transaction::type_id::create("request");
        start_item(req);
        if(!req.randomize() with {
            xact_type==(local::writing ? svt_axi_transaction::WRITE : svt_axi_transaction::READ);
            addr==local::address;
            burst_length==1;
            burst_size==$clog2(pdma_configuration::REGISTER_WORD_BYTES);
        }) `uvm_fatal("MMIO_STIMULUS","Cannot generate register access")
        if(writing) begin
            req.data[0]=data;
            req.wstrb[0]=strobes;
        end
        finish_item(req);
        get_response(result);
    endtask
endclass

virtual class pdma_register_bus_test extends pdma_base_test;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    protected task access(bit writing,uvm_reg_addr_t address,bit [63:0] data,bit [7:0] strobes,
            bit [1:0] expected);
        pdma_register_beat beat=new;
        bit [1:0] response;
        beat.writing=writing; beat.address=address; beat.data=data; beat.strobes=strobes;
        beat.start(env.host_bus.master[0].sequencer);
        response=writing ? beat.result.bresp : beat.result.rresp[0];
        if(response!==expected || (!writing && beat.result.data[0]!==0))
            `uvm_fatal("MMIO_RESPONSE",$sformatf("write=%b address=%h strobe=%h expected=%0d response=%0d data=%h",
                writing,address,strobes,expected,response,beat.result.data[0]))
    endtask
endclass

class pdma_register_strobes_test extends pdma_register_bus_test;
    `uvm_component_utils(pdma_register_strobes_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        localparam int BUS_BYTES=pdma_configuration::REGISTER_WORD_BYTES;
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        pdma_channel channel=flow_.channel;
        uvm_reg base=channel.registers.command_block.base_reg;
        uvm_reg_addr_t address=base.get_address();
        uvm_reg_data_t original={$urandom,$urandom},observed;
        channel.reset();
        channel.write_reg(base,original);
        access(1,address,~original,0,svt_axi_transaction::OKAY);
        // Legal AXI strobes that do not cover one complete PDMA word.
        for(int lane=0;lane<BUS_BYTES;lane++)
            access(1,address,~original,1<<lane,svt_axi_transaction::SLVERR);
        for(int offset=1;offset<4;offset++) begin
            // Only assert AXI lanes at or above the unaligned start address.
            bit [7:0] strobes=((1<<BUS_BYTES)-1) & ~((1<<offset)-1);
            access(1,address+offset,~original,strobes,svt_axi_transaction::SLVERR);
            access(0,address+offset,0,0,svt_axi_transaction::SLVERR);
        end
        channel.read_reg(base,observed);
        if(observed!==original) `uvm_fatal("MMIO_STROBE","Empty or rejected write changed the command base")
        // Replace each half with the other half still observable through RAL.
        for(int half=0;half<2;half++) begin
            int lane=(half*4)%BUS_BYTES;
            bit [31:0] word_=~original[32*half+:32];
            access(1,address+4*half,64'(word_)<<(8*lane),8'h0f<<lane,svt_axi_transaction::OKAY);
            original[32*half+:32]=word_;
            channel.read_reg(base,observed);
            if(observed!==original) `uvm_fatal("MMIO_STROBE","Word write corrupted its neighbor or missed its lane")
        end
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

// Probe each unmapped single-bit alias of a writable register. Derive occupied
// bytes from this profile's RAL, including registers of the other channels.
class pdma_register_decode_test extends pdma_register_bus_test;
    `uvm_component_utils(pdma_register_decode_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual task run_scenario();
        localparam int BUS_BYTES=pdma_configuration::REGISTER_WORD_BYTES;
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        uvm_reg base=flow_.channel.registers.command_block.base_reg;
        uvm_reg_addr_t address=base.get_address();
        uvm_reg registers[$];
        uvm_reg_data_t original=64'h1234_5678_9abc_def0,observed;
        int rejected=0;
        env.device.registers.get_registers(registers,UVM_HIER);
        flow_.channel.reset(); flow_.channel.write_reg(base,original);
        for(int b=$clog2(BUS_BYTES);b<32;b++) begin
            uvm_reg_addr_t candidate=address^(64'd1<<b);
            bit occupied=0;
            foreach(registers[i]) begin
                uvm_reg_addr_t first=registers[i].get_address();
                if(candidate+BUS_BYTES>first && candidate<first+registers[i].get_n_bytes()) occupied=1;
            end
            if(occupied) continue;
            access(1,candidate,~original,(1<<BUS_BYTES)-1,svt_axi_transaction::DECERR);
            access(0,candidate,0,0,svt_axi_transaction::DECERR);
            flow_.channel.read_reg(base,observed);
            if(observed!==original) `uvm_fatal("MMIO_ALIAS","Rejected write modified the addressed register's alias")
            rejected++;
        end
        if(rejected==0) `uvm_fatal("MMIO_ALIAS","No unmapped address tested")
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass
