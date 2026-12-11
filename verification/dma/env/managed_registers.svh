// Keep each writable register in exactly one physical sequencer's map.
// Both discovery views read constants. All offsets come from the contract.
class pdma_managed_registers extends DmaRegisters;
    `uvm_object_utils(pdma_managed_registers)
    uvm_reg_map admin_map;
    DmaDiscovery admin_discovery;
    function new(string name="registers"); super.new(name); endfunction
    virtual function void build(input longint unsigned p_channel_count,input int unsigned bus_bytes=4);
        import pdma_rtl_DmaRegistersLayout::*;
        default_map=create_map("work",0,bus_bytes,UVM_LITTLE_ENDIAN,1);
        admin_map=create_map("admin",0,bus_bytes,UVM_LITTLE_ENDIAN,1);
        discovery_block=DmaDiscovery::type_id::create("discovery_block");
        discovery_block.configure(this); discovery_block.build(bus_bytes);
        default_map.add_submap(discovery_block.default_map,discovery_offset(p_channel_count));
        admin_discovery=DmaDiscovery::type_id::create("admin_discovery");
        admin_discovery.configure(this); admin_discovery.build(bus_bytes);
        admin_map.add_submap(admin_discovery.default_map,discovery_offset(p_channel_count));
        admin_block=DmaAdmin::type_id::create("admin_block");
        admin_block.configure(this); admin_block.build(p_channel_count,bus_bytes);
        admin_map.add_submap(admin_block.default_map,admin_offset(p_channel_count));
        channels_block=new[p_channel_count];
        foreach(channels_block[i]) begin
            channels_block[i]=ChannelBlock::type_id::create($sformatf("channels_block_%0d",i));
            channels_block[i].configure(this); channels_block[i].build(bus_bytes);
            default_map.add_submap(channels_block[i].default_map,
                channels_offset(p_channel_count)+i*channels_stride(p_channel_count));
        end
    endfunction
endclass
