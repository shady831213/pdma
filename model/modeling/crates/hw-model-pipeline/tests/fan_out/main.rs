//! Application-defined one-to-many delivery contracts.

mod asynchronous;
/// Branch stages and request types used by the fan-out tests.
pub mod fixtures;
mod lifecycle;
/// Routing policies used by the fan-out tests.
pub mod policies;
mod routing;
mod terminal;
