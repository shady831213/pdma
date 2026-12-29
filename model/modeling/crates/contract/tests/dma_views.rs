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
