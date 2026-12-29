// Use raw AXI traffic for forbidden addresses; normal software uses RAL on its own port.
class pdma_register_roles_test extends pdma_register_bus_test;
    `uvm_component_utils(pdma_register_roles_test)
    function new(string name,uvm_component parent); super.new(name,parent); endfunction
`ifdef PDMA_SPLIT_CFG
    // Walk the same contract map the driver uses. The channel is idle, so the
    // Work frontdoor provides a stable reference for every readable Admin beat.
    local task check_diagnostics(pdma_channel ch);
        localparam int BUS_BYTES=pdma_configuration::REGISTER_WORD_BYTES;
        uvm_reg leaves[$];
        ch.registers.get_registers(leaves);
        foreach(leaves[i]) begin
            uvm_reg_data_t value;
            uvm_reg_addr_t addr=leaves[i].get_address();
            if(leaves[i].get_rights()=="WO") begin
                access(0,addr,0,0,svt_axi_transaction::SLVERR,env.admin_port);
                continue;
            end
            ch.read_reg(leaves[i],value);
            for(int pos=0;pos<leaves[i].get_n_bytes();pos+=BUS_BYTES) begin
                uvm_reg_data_t beat=value>>(8*pos);
                if(BUS_BYTES==4) beat &= 64'hffff_ffff;
                beat <<= 8*(addr%BUS_BYTES);
                access(0,addr+pos,0,0,svt_axi_transaction::OKAY,env.admin_port,-1,beat);
            end
        end
    endtask

    local task check_admin_base(pdma_channel ch);
        localparam int BUS_BYTES=pdma_configuration::REGISTER_WORD_BYTES;
        uvm_reg base_reg=ch.registers.command_block.base_reg;
        uvm_reg_data_t value;
        env.device.driver.reset_channel(ch);
        @(negedge env.control.core_clk); env.control.admin_work_write_enable=1;
        for(int pos=0;pos<base_reg.get_n_bytes();pos+=BUS_BYTES)
            access(1,base_reg.get_address()+pos,'1,(1<<BUS_BYTES)-1,svt_axi_transaction::OKAY,env.admin_port);
        ch.read_reg(base_reg,value);
        if(value!=='1) `uvm_fatal("ADMIN_BASE","Privileged writes did not reach the Work register")
        // A granted Admin write and a Work write may reach the same channel
        // on different edges, or contend for its single write port. Check the
        // actual B response against register state in either ordering.
        begin
            pdma_register_beat admin=new;
            uvm_reg mask=ch.registers.control_block.irq_block.mask_reg;
            admin.writing=1; admin.address=mask.get_address();
            admin.data=64'd1<<(8*(admin.address%BUS_BYTES));
            admin.strobes=8'h0f<<(admin.address%BUS_BYTES);
            fork
                ch.write_reg(base_reg,0);
                admin.start(env.admin_port.bus.master[0].sequencer);
            join
            if(!(admin.result.bresp inside {svt_axi_transaction::OKAY,svt_axi_transaction::SLVERR}))
                `uvm_fatal("ADMIN_CONTENTION","Unexpected response to a mapped Admin write")
            ch.read_reg(mask,value);
            if(value!==uvm_reg_data_t'(admin.result.bresp==svt_axi_transaction::OKAY))
                `uvm_fatal("ADMIN_CONTENTION","Mask disagrees with the Admin response")
            ch.read_reg(base_reg,value);
            if(value!==0) `uvm_fatal("WORK_CONTENTION","A privileged write displaced Work")
        end
        @(negedge env.control.core_clk); env.control.admin_work_write_enable=0;
        check_diagnostics(ch);
        ch.write_reg(base_reg,'1);
        check_diagnostics(ch);
        ch.configure();
    endtask
`endif
    // Each owner has its own readback leaf, even on a single Direct port.
    local task check_work_access(pdma_channel ch);
        uvm_reg mask=ch.registers.control_block.irq_block.mask_reg;
        uvm_reg_data_t value;
        ch.write_reg(mask,1);
        ch.read_reg(mask,value);
        if(value!==1) `uvm_fatal("WORK_MASK","Work access failed")
        ch.write_reg(mask,0);
        ch.sync_work_writes();
        ch.read_reg(mask,value);
        if(value!==0) `uvm_fatal("WORK_MASK","Mask survived ordered readback")
    endtask

    virtual task run_scenario();
        pdma_task_flow flow_=env.device.task_flow();
        uvm_reg reset_reg=env.device.driver.channel_reset_reg(flow_.channel);
        bit upper=platform.REGISTER_WORD_BYTES==8 && reset_reg.get_address()%8==4;
        uvm_reg_data_t value;
`ifdef PDMA_SPLIT_CFG
        uvm_reg mask=flow_.channel.registers.control_block.irq_block.mask_reg;
        pdma_managed_registers model;
        uvm_reg_data_t work_caps;
        int mask_lane=mask.get_address()%platform.REGISTER_WORD_BYTES;
        if(!$cast(model,env.device.registers)) `uvm_fatal("MMIO_MAP","Missing managed maps")
        // Concurrent software transactions through genuinely independent AXI masters.
        fork
            access(1,reset_reg.get_address(),upper ? 64'h1_00000000 : 1,upper ? 'hf0 : 'h0f,
                svt_axi_transaction::DECERR,env.work_port);
            access(0,mask.get_address(),0,0,svt_axi_transaction::OKAY,env.admin_port);
        join
        access(1,mask.get_address(),0,mask.get_address()%8==4 && platform.REGISTER_WORD_BYTES==8 ? 'hf0 : 'h0f,
            svt_axi_transaction::SLVERR,env.admin_port);
        access(1,mask.get_address(),0,0,svt_axi_transaction::SLVERR,env.admin_port);
        flow_.channel.write_reg(mask,1);
        access(0,mask.get_address(),0,0,svt_axi_transaction::OKAY,env.admin_port,-1,64'd1<<(mask_lane*8));
        @(negedge env.control.core_clk); env.control.admin_work_write_enable=1;
        access(1,mask.get_address(),64'd2<<(mask_lane*8),8'h0f<<mask_lane,svt_axi_transaction::OKAY,env.admin_port);
        flow_.channel.read_reg(mask,value);
        if(value!==2) `uvm_fatal("ADMIN_WRITE","Work did not observe the Admin write")
        flow_.channel.write_reg(mask,1);
        @(negedge env.control.core_clk); env.control.admin_work_write_enable=0;
        access(0,mask.get_address(),0,0,svt_axi_transaction::OKAY,env.admin_port,-1,64'd1<<(mask_lane*8));
        access(0,reset_reg.get_address(),0,0,svt_axi_transaction::DECERR,env.work_port);
        env.device.driver.read_reg(model.admin_discovery.channel_num_reg,value);
        if(value!==platform.channel_count) `uvm_fatal("ADMIN_DISCOVERY","Wrong population")
        flow_.channel.read_reg(model.discovery_block.capabilities_reg,work_caps);
        env.device.driver.read_reg(model.admin_discovery.capabilities_reg,value);
        if(value!==work_caps) `uvm_fatal("ADMIN_DISCOVERY","Ports advertised different capabilities")
        foreach(env.device.driver.channels[i]) check_admin_base(env.device.driver.channels[i]);
`else
        env.device.driver.read_reg(reset_reg,value);
        if(value!==0) `uvm_fatal("DIRECT_ADMIN","Unexpected channel reset")
`endif
        foreach(env.device.driver.channels[i]) check_work_access(env.device.driver.channels[i]);
        flow_.open(settings()); flow_.submit(); flow_.expect_fence(); flow_.close(); cases++;
    endtask
endclass
