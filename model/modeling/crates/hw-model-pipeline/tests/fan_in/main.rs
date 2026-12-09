//! Completed-value fan-in and queue acceptance contracts.

mod asynchronous;
mod composition;
mod lifecycle;
/// Fan-in selection policies.
pub mod policy;
mod selection;
/// Input and output stages for fan-in tests.
pub mod sources;
