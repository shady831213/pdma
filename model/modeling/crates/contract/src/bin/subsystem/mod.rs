//! Shared management ABI roots for firmware, hardware and testbench exports.
//! The schema traversal adds referenced definitions transitively.
use hw_model_schema::ast::SchemaSet;

/// PF and firmware share these memory records.
pub fn records() -> SchemaSet {
    use pdma_model_contract::control::{
        ControlEvent, ControlQueue, ControlRequest, ControlResponse,
    };
    let mut roots = SchemaSet::new();
    roots.add::<ControlQueue>();
    roots.add::<ControlRequest>();
    roots.add::<ControlResponse>();
    roots.add::<ControlEvent>();
    roots
}

/// Management hardware outside the independently reusable DMA.
pub fn registers() -> SchemaSet {
    use pdma_model_contract::hw_components::{
        context::ContextTableRegisters, control::ControlRegisters, firmware::FirmwareRegisters,
        windows::ChannelWindowRegisters,
    };
    let mut roots = SchemaSet::new();
    roots.add::<FirmwareRegisters>();
    roots.add::<ControlRegisters>();
    roots.add::<ChannelWindowRegisters>();
    roots.add::<ContextTableRegisters>();
    roots
}
