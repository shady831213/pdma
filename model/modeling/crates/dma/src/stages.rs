mod candidate;
mod data_path;
mod execution;
mod fetch;
mod opcodes;
mod operations;
mod retire;
#[cfg(test)]
mod tests;

use crate::{ChunkInput, Completion, Dma, ExecutionContext, Flow};
pub use candidate::{Candidate, CommandRequest, RetainedTask};
pub use data_path::Hardware;
pub use execution::{CheckRanges, CommandExecution, PrepareChunk, ReadCopy, WriteCopy};
pub use fetch::Fetch;
use hw_model_pipeline::{PipelineExt, Stage, StagePorts, Then};
pub use retire::Retire;
use std::convert::Infallible;

/// One concrete chunk transferred through preparation, read and write.
pub type CopyChunk = Then<PrepareChunk, Then<ReadCopy, WriteCopy>>;
/// Execution of an accepted command using bounded chunk stages.
pub type Execution = CommandExecution<CopyChunk>;
/// Default command execution through bounded Copy chunks.
pub type Pipeline = Execution;
impl<M, SB> Dma<M, SB> {
    /// Wires one finite opaque execution graph over selected channel resources.
    pub fn hardware_with<S>(&self, pipeline: S) -> Hardware<S>
    where
        S: StagePorts<Input = Flow<ChunkInput>, Output = Flow<Completion>, Error = Infallible>
            + for<'a> Stage<ExecutionContext<'a, M, SB>>,
    {
        Hardware::new(pipeline, self.channels.len())
    }
}
impl<M: hw_model_io::memory::MemoryAccess<SB>, SB> Dma<M, SB> {
    /// Builds the finite connected command admission and bounded execution graph.
    pub fn hardware(&self) -> Hardware
    where
        M::Error: Into<crate::MemoryFailure>,
    {
        let transfer = ReadCopy::default().then(WriteCopy::default());
        let chunks = PrepareChunk::default().then(transfer);
        self.hardware_with(CommandExecution::new(chunks))
    }
}
