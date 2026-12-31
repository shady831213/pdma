//! Permission projection across expanded registers and bank templates.
use hw_model_schema::Access;
use pdma_model_contract::dma::{ChannelBlock, DmaDiscovery, DmaRegisters, DmaRegistersRegisterId};
use pdma_model_contract::view::RegisterView;

#[test]
fn host_bank_templates_and_expanded_leaves_exclude_administration() {
    // Given: multiple data and administration blocks with overlapping local offsets.
    let count = 3;
    let layout = DmaRegisters::new(count).unwrap();
    let work = ChannelBlock::resolve().unwrap();
    // When: projecting the managed Host's register view.
    let host = RegisterView::Host.dma(&layout).unwrap();
    // Then: both representations retain all data registers and no admin registers.
    for bank in host.banks() {
        for register in bank.registers() {
            assert!(matches!(register.id(), DmaRegistersRegisterId::Channels));
        }
        if bank
            .registers()
            .first()
            .is_some_and(|r| r.id() == DmaRegistersRegisterId::Channels)
        {
            assert_eq!(bank.registers().len(), work.registers().len());
        }
    }
    let public = DmaDiscovery::resolve().unwrap();
    assert_eq!(
        host.registers().len(),
        public.registers().len() + count * work.registers().len()
    );
    assert_eq!(
        host.registers()
            .iter()
            .filter(|r| r.path().ends_with(".control.work_sync")
                && r.definition().access() == Access::ReadOnly)
            .count(),
        count
    );
    assert_eq!(
        host.registers().first().unwrap().definition().access(),
        Access::ReadOnly
    );
}

#[test]
fn physical_paths_preserve_role_boundaries() -> Result<(), Box<dyn std::error::Error>> {
    // Given a physical register layout and both role projections.
    let layout = DmaRegisters::new(3)?;
    let host = RegisterView::Host.dma(&layout)?;
    let firmware = RegisterView::Firmware.dma(&layout)?;
    // When locating the selected channel's reset and IRQ gate.
    let dma = layout.hier();
    let reset = dma.admin().channels(2).ok_or("admin")?.reset();
    let gate = dma.channels(2).ok_or("channel")?.control().irq().enable();
    // Then the physical reset exists only in firmware's view. Both roles see the gate.
    assert_eq!(reset.definition().access(), Access::ReadWrite);
    assert!(host.locate(reset.offset()).is_none());
    assert!(firmware.locate(reset.offset()).is_some());
    for view in [&host, &firmware] {
        let register = view.locate(gate.offset()).ok_or("IRQ gate")?;
        assert_eq!(register.definition().access(), Access::ReadWrite);
        assert!(register.path().ends_with("channels[2].control.irq.enable"));
    }
    Ok(())
}
