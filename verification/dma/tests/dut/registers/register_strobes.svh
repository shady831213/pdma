// RAL emits whole register accesses. Drive one AXI4-Lite beat when the
// byte enables or the unaligned address are part of the stimulus.
class pdma_register_beat extends svt_axi_master_base_sequence;
    bit writing;
    uvm_reg_addr_t address;
    bit [63:0] data;
    bit [7:0] strobes;
    int response_delay=-1;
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
            if(local::response_delay>=0 && local::writing) {
                reference_event_for_bready_delay==svt_axi_transaction::BVALID;
                bready_delay==local::response_delay;
            }
            if(local::response_delay>=0 && !local::writing) {
                reference_event_for_rready_delay==svt_axi_transaction::RVALID;
                rready_delay[0]==local::response_delay;
            }
        }) `uvm_fatal("MMIO_STIMULUS","Cannot generate register access")
        if(writing) begin
            req.data[0]=data;
            req.wstrb[0]=strobes;
        end
        finish_item(req);
        get_response(result);
    endtask
endclass

// Keep several independent requests live on each AXI-Lite direction. Use
// distinct sequence objects so RAL's per-register lock cannot serialize them.
class pdma_register_queue_test extends pdma_base_test;
    `uvm_component_utils(pdma_register_queue_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.register_outstanding=8;
        clocks.select_mode("target"); clocks.jitter='{default:0};
        clocks.period_ns[1]=8*clocks.period_ns[0];
    endfunction
    local task exercise_queue(pdma_register_port port, uvm_reg write_target,
            uvm_reg read_target, uvm_reg_data_t expected);
        svt_axi_vif bus;
        bit done,aw_stall,w_stall,ar_stall;
        if(!uvm_config_db#(svt_axi_vif)::get(port,"bus","vif",bus))
            `uvm_fatal("MMIO_QUEUE",port.get_full_name())
        fork
            begin
                for(int i=0;i<8;i++) begin
                    automatic bit wr=bit'(i);
                    fork begin
                        pdma_register_beat beat=new;
                        bit [63:0] lane_mask=pdma_configuration::REGISTER_WORD_BYTES==8 && write_target.get_address()%8==4 ?
                            64'h1_00000000 : 1;
                        beat.writing=wr; beat.address=wr ? write_target.get_address() : read_target.get_address();
                        beat.strobes=lane_mask==1 ? 'h0f : 'hf0; beat.data=lane_mask;
                        beat.start(port.bus.master[0].sequencer);
                        if(wr) begin
                            if(beat.result.bresp!==svt_axi_transaction::OKAY)
                                `uvm_fatal("MMIO_QUEUE","Queued register write failed")
                        end else begin
                            bit upper=pdma_configuration::REGISTER_WORD_BYTES==8 && beat.address%8==4;
                            if(beat.result.rresp[0]!==svt_axi_transaction::OKAY ||
                               (beat.result.data[0]>>(upper ? 32 : 0))!==expected)
                                `uvm_fatal("MMIO_QUEUE","Queued read returned the wrong value")
                        end
                    end join_none
                end
                wait fork;
                done=1;
            end
            while(!done) begin
                @(posedge bus.common_aclk);
                aw_stall |= bus.master_if[0].awvalid && !bus.master_if[0].awready;
                w_stall |= bus.master_if[0].wvalid && !bus.master_if[0].wready;
                ar_stall |= bus.master_if[0].arvalid && !bus.master_if[0].arready;
            end
        join
        if(!(aw_stall && w_stall && ar_stall))
            `uvm_fatal("MMIO_QUEUE","Expected address and data backpressure on both directions")
    endtask
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_channel ch=flow_.channel;
        uvm_reg mask=ch.registers.control_block.irq_block.mask_reg;
        uvm_reg_data_t readback;
`ifdef PDMA_SPLIT_CFG
        pdma_managed_registers model;
        uvm_reg enable=env.device.driver.registers.irq_enable_reg;
        uvm_reg_data_t previous_enable;
        if(!$cast(model,env.device.registers)) `uvm_fatal("MMIO_MAP","Missing managed maps")
        env.device.driver.read_reg(enable,previous_enable);
        fork
            exercise_queue(env.work_port,mask,ch.registers.command_block.capacity_reg,platform.command_capacity);
            exercise_queue(env.admin_port,enable,model.admin_discovery.channel_num_reg,platform.channel_count);
        join
        env.device.driver.read_reg(enable,readback);
        if(readback!==1) `uvm_fatal("MMIO_QUEUE","Queued admin writes failed readback")
        env.device.driver.write_reg(enable,previous_enable);
`else
        exercise_queue(env.work_port,mask,ch.registers.command_block.capacity_reg,platform.command_capacity);
`endif
        ch.read_reg(mask,readback);
        if(readback!==1) `uvm_fatal("MMIO_QUEUE","Queued writes failed readback")
        ch.write_reg(mask,0);
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

// A read can be accepted while an earlier write is crossing to the core.
class pdma_register_overlap_test extends pdma_base_test;
    `uvm_component_utils(pdma_register_overlap_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    virtual function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        platform.register_outstanding=2;
        platform.register_default_ready=1;
        clocks.period_ns[1]=8*clocks.period_ns[0];
    endfunction
    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        pdma_channel ch=flow_.channel;
        svt_axi_vif bus;
        uvm_reg mask=ch.registers.control_block.irq_block.mask_reg;
        uvm_reg_data_t capacity, observed;
        bit responded=0;
        if(!uvm_config_db#(svt_axi_vif)::get(this,"env.work_port.bus","vif",bus))
            `uvm_fatal("MMIO_OVERLAP","Missing host bus")
        fork
            ch.write_reg(mask,1);
            begin
                // AW and W may arrive in either order. Waiting for AW alone
                // would let the read dispatch first when W is late.
                fork
                    @(posedge bus.common_aclk iff (bus.master_if[0].awvalid && bus.master_if[0].awready));
                    @(posedge bus.common_aclk iff (bus.master_if[0].wvalid && bus.master_if[0].wready));
                join
                ch.read_reg(ch.registers.command_block.capacity_reg,capacity);
            end
            begin
                @(posedge bus.common_aclk iff (bus.master_if[0].bvalid));
                responded=1;
            end
            begin
                @(posedge bus.common_aclk iff (bus.master_if[0].arvalid && bus.master_if[0].arready));
                @(posedge bus.common_aclk);
                if(responded || bus.master_if[0].bvalid)
                    `uvm_fatal("MMIO_OVERLAP","Read address did not remain pending across the write")
            end
        join
        ch.read_reg(mask,observed);
        if(capacity!==platform.command_capacity || observed!==1)
            `uvm_fatal("MMIO_OVERLAP","Concurrent read or write returned the wrong register value")
        ch.write_reg(mask,0);
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass

virtual class pdma_register_bus_test extends pdma_base_test;
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
    protected task access(bit writing,uvm_reg_addr_t address,bit [63:0] data,bit [7:0] strobes,
            bit [1:0] expected,pdma_register_port port=null,int response_delay=-1,bit [63:0] expected_data=0);
        pdma_register_beat beat=new;
        bit [1:0] response;
        beat.writing=writing; beat.address=address; beat.data=data; beat.strobes=strobes;
        beat.response_delay=response_delay;
        if(port==null) port=env.work_port;
        beat.start(port.bus.master[0].sequencer);
        response=writing ? beat.result.bresp : beat.result.rresp[0];
        if(response!==expected || (!writing && beat.result.data[0]!==expected_data))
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
`ifdef PDMA_SPLIT_CFG
        pdma_managed_registers model;
        uvm_reg_addr_t discovery;
        if(!$cast(model,env.device.registers)) `uvm_fatal("MMIO_MAP","Missing managed maps")
        discovery=model.admin_discovery.channel_num_reg.get_address();
        access(1,discovery,'1,0,svt_axi_transaction::OKAY,env.admin_port);
        for(int lane=0;lane<BUS_BYTES;lane++) begin
            bit [7:0] one=1<<lane;
            access(1,discovery,'1,one,svt_axi_transaction::SLVERR,env.admin_port);
            access(1,discovery,'1,((1<<BUS_BYTES)-1)^one,svt_axi_transaction::SLVERR,env.admin_port);
        end
        // A rejected access must retain its error until this master accepts it.
        // Use both alternating byte masks, including on the 64-bit frontdoor.
        for(int parity=0;parity<2;parity++) begin
            bit [7:0] alternate='0;
            for(int lane=parity;lane<BUS_BYTES;lane+=2) alternate[lane]=1;
            access(1,discovery,'1,alternate,svt_axi_transaction::SLVERR,env.admin_port,
                parity ? `SVT_AXI_MAX_WRITE_RESP_DELAY : 0);
        end
        access(0,discovery+1,0,0,svt_axi_transaction::SLVERR,env.admin_port,`SVT_AXI_MAX_RREADY_DELAY);
        env.device.driver.read_reg(model.admin_discovery.channel_num_reg,observed);
        if(observed!==platform.channel_count) `uvm_fatal("ADMIN_DISCOVERY","Read-only value changed")
`endif
        env.device.driver.reset_channel(channel);
        channel.write_reg(base,original);
        access(1,address,~original,0,svt_axi_transaction::OKAY);
        // Legal AXI strobes that do not cover one complete PDMA word.
        for(int lane=0;lane<BUS_BYTES;lane++)
            access(1,address,~original,1<<lane,svt_axi_transaction::SLVERR);
        // Alternating lanes are legal on AXI-Lite. Neither mask supplies a
        // whole register word, even when the access spans two 32-bit words.
        for(int parity=0;parity<2;parity++) begin
            bit [7:0] alternate='0;
            for(int lane=parity;lane<BUS_BYTES;lane+=2) alternate[lane]=1;
            access(1,address,~original,alternate,svt_axi_transaction::SLVERR,env.work_port,
                parity ? `SVT_AXI_MAX_WRITE_RESP_DELAY : 0);
            channel.read_reg(base,observed);
            if(observed!==original) `uvm_fatal("MMIO_STROBE","Alternating lanes changed the command base")
        end
        for(int offset=1;offset<4;offset++) begin
            // Only assert AXI lanes at or above the unaligned start address.
            bit [7:0] strobes=((1<<BUS_BYTES)-1) & ~((1<<offset)-1);
            access(1,address+offset,~original,strobes,svt_axi_transaction::SLVERR);
            access(0,address+offset,0,0,svt_axi_transaction::SLVERR,env.work_port,
                offset==1 ? `SVT_AXI_MAX_RREADY_DELAY : 0);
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
    local task check_aliases(pdma_register_port port, uvm_reg target, uvm_reg_data_t original,
                             bit [7:0] strobes);
        localparam int BUS_BYTES=pdma_configuration::REGISTER_WORD_BYTES;
        uvm_reg_map map=target.get_default_map();
        uvm_reg_map root_map=map.get_root_map();
        uvm_reg registers[$];
        uvm_reg_addr_t address=target.get_address();
        int rejected=0;
`ifdef PDMA_SPLIT_CFG
        uvm_reg work_registers[$];
        if(port==env.admin_port)
            env.device.registers.discovery_block.get_default_map().get_root_map().get_registers(work_registers,UVM_HIER);
`endif
        root_map.get_registers(registers,UVM_HIER);
        for(int b=$clog2(BUS_BYTES);b<32;b++) begin
            uvm_reg_addr_t candidate=address^(64'd1<<b);
            uvm_reg_data_t observed;
            uvm_status_e status;
            bit occupied=0, diagnostic_alias=0;
            foreach(registers[i]) begin
                uvm_reg_addr_t first=registers[i].get_address();
                if(candidate+BUS_BYTES>first && candidate<first+registers[i].get_n_bytes()) occupied=1;
            end
            if(occupied) continue;
`ifdef PDMA_SPLIT_CFG
            // Work-only address aliases still deny Admin writes; readable work leaves
            // are legitimate observations and are exercised in the role test.
            foreach(work_registers[i])
                if(candidate>=work_registers[i].get_address() &&
                   candidate<work_registers[i].get_address()+work_registers[i].get_n_bytes()) diagnostic_alias=1;
`endif
            access(1,candidate,~original,strobes,diagnostic_alias ? svt_axi_transaction::SLVERR : svt_axi_transaction::DECERR,port);
            if(!diagnostic_alias) access(0,candidate,0,0,svt_axi_transaction::DECERR,port);
            target.read(status,observed,UVM_FRONTDOOR);
            if(status!=UVM_IS_OK || observed!==original)
                `uvm_fatal("MMIO_ALIAS",$sformatf("Rejected write aliased %s",target.get_full_name()))
            rejected++;
        end
        if(rejected==0) `uvm_fatal("MMIO_ALIAS","No unmapped address tested")
    endtask
    virtual task run_scenario();
        localparam int BUS_BYTES=pdma_configuration::REGISTER_WORD_BYTES;
        pdma_task_flow flow_=env.device.task_flow(platform.channel_count-1);
        uvm_reg base=flow_.channel.registers.command_block.base_reg;
        uvm_reg_data_t original=64'h1234_5678_9abc_def0;
`ifdef PDMA_SPLIT_CFG
        uvm_reg enable=env.device.driver.registers.irq_enable_reg;
        pdma_managed_registers model;
        uvm_reg_data_t saved_enable,observed;
        if(!$cast(model,env.device.registers)) `uvm_fatal("MMIO_MAP","Missing managed maps")
        env.device.driver.read_reg(enable,saved_enable);
        env.device.driver.write_reg(enable,1);
        check_aliases(env.admin_port,enable,1,8'h0f<<(enable.get_address()%BUS_BYTES));
        // At the last byte only its own strobe is legal. Alignment takes
        // precedence over decoding on both the read and the write paths.
        access(1,32'hffff_ffff,'1,1<<(BUS_BYTES-1),svt_axi_transaction::SLVERR,env.admin_port);
        access(0,32'hffff_ffff,0,0,svt_axi_transaction::SLVERR,env.admin_port);
        env.device.driver.read_reg(model.admin_discovery.channel_num_reg,observed);
        if(observed!==platform.channel_count) `uvm_fatal("ADMIN_ALIAS","Discovery failed after rejected access")
        env.device.driver.write_reg(enable,saved_enable);
`endif
        env.device.driver.reset_channel(flow_.channel);
        flow_.channel.write_reg(base,original);
        check_aliases(env.work_port,base,original,(1<<BUS_BYTES)-1);
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass
