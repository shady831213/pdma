mod chunks;
mod copy;
mod validate;

pub use chunks::PrepareChunk;
pub use copy::{ReadCopy, WriteCopy};
pub use validate::CheckRanges;
pub(super) use validate::Install;

use crate::{ChunkInput, Completion, Error, ExecutionContext, Flow};
use hw_model_pipeline::{Stage, StagePorts, StepOutcome};
use std::convert::Infallible;

/// Executes successive chunks of one accepted command through the same child graph.
#[derive(Debug)]
pub struct CommandExecution<C> {
    chunks: C,
    input: Option<Flow<ChunkInput>>,
    busy: bool,
}

impl<C> CommandExecution<C>
where
    C: StagePorts<Input = Flow<ChunkInput>, Output = Flow<Completion>, Error = Infallible>,
{
    /// Runs a chunk pipeline until the command completes or suspends.
    ///
    /// Each chunk must produce a completion. Preparation alone yields a chunk.
    ///
    /// ```compile_fail,E0271
    /// use pdma_model_dma::{CommandExecution, PrepareChunk};
    /// let _ = CommandExecution::new(PrepareChunk::default());
    /// ```
    pub const fn new(chunks: C) -> Self {
        Self {
            chunks,
            input: None,
            busy: false,
        }
    }
}

impl<C> StagePorts for CommandExecution<C> {
    type Input = Flow<ChunkInput>;
    type Output = Flow<Completion>;
    type Error = Infallible;
}

impl<M, SB, C> Stage<ExecutionContext<'_, M, SB>> for CommandExecution<C>
where
    C: StagePorts<Input = Flow<ChunkInput>, Output = Flow<Completion>, Error = Infallible>
        + for<'a> Stage<ExecutionContext<'a, M, SB>>,
{
    fn step(
        &mut self,
        context: &mut ExecutionContext<'_, M, SB>,
        input: &mut Option<Self::Input>,
    ) -> StepOutcome<Self::Output, Self::Error> {
        if !self.busy {
            let Some(input) = input.take() else {
                return StepOutcome::InProgress;
            };
            self.input = Some(input);
            self.busy = true;
        }
        let output = match self.chunks.step(context, &mut self.input) {
            StepOutcome::InProgress => return StepOutcome::InProgress,
            StepOutcome::Complete(Ok(output)) => output,
            StepOutcome::Complete(Err(error)) => match error {},
        };
        let next = output.status().and_then(|()| {
            if output.data().is_some() {
                return Ok(None);
            }
            let Some(work) = output.work else {
                return Ok(None);
            };
            let selected = context.select(work)?;
            selected.lifecycle()?;
            if *selected.active != Some(work) {
                return Ok(None);
            }
            let accepted = selected.selected.work.as_ref().ok_or(Error::Reset)?;
            let progress = accepted.progress.as_ref().ok_or(Error::Routing)?;
            if progress.remaining == 0 {
                return Err(Error::Routing);
            }
            Ok(Some(ChunkInput::next(work)))
        });
        match next {
            Ok(Some(next)) => {
                self.input = Some(Flow::new(output.work, Ok(Some(next))));
                StepOutcome::InProgress
            }
            Ok(None) => {
                self.input = None;
                self.busy = false;
                StepOutcome::Complete(Ok(output))
            }
            Err(error) => {
                self.input = None;
                self.busy = false;
                StepOutcome::Complete(Ok(output.stop(error)))
            }
        }
    }
}
