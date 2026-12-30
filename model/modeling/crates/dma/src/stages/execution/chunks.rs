use crate::{Chunk, ChunkInput, ExecutionContext, Flow};
use hw_model_io::memory::{BoundMemory, MemoryAccess};
use hw_model_pipeline::{Stage, StagePorts, StepOutcome};
use pdma_model_contract::dma::{ContextId, DmaAccess};

/// Selects the next bounded chunk using the channel-owned traversal cursors.
#[derive(Debug, Default)]
pub struct PrepareChunk {
    state: Option<Flow<ChunkInput>>,
}

impl StagePorts for PrepareChunk {
    type Input = Flow<ChunkInput>;
    type Output = Flow<Chunk>;
    type Error = std::convert::Infallible;
}

impl<M: MemoryAccess<SB>, SB> Stage<ExecutionContext<'_, M, SB>> for PrepareChunk {
    fn step(
        &mut self,
        context: &mut ExecutionContext<'_, M, SB>,
        input: &mut Option<Self::Input>,
    ) -> StepOutcome<Self::Output, Self::Error> {
        if self.state.is_none() {
            let Some(input) = input.take() else {
                return StepOutcome::InProgress;
            };
            self.state = Some(input);
        }
        Flow::advance(&mut self.state, context, |state, context| {
            let Some(input) = state.as_mut() else {
                return StepOutcome::Complete(Ok(None));
            };
            let work = input.work;
            match context.ready(work) {
                Ok(true) => {}
                Ok(false) => return StepOutcome::InProgress,
                Err(error) => {
                    return StepOutcome::Complete(Err(error));
                }
            }
            let Some(accepted) = context.selected.work.as_mut() else {
                return StepOutcome::Complete(Err(crate::Error::Routing));
            };
            if accepted.unread.is_some() || accepted.payload.is_some() {
                return StepOutcome::Complete(Ok(None));
            }
            let Some(progress) = accepted.progress.as_mut() else {
                return StepOutcome::Complete(Err(crate::Error::Routing));
            };
            let memory = BoundMemory::new(
                context.memory,
                (context.sideband)(DmaAccess {
                    channel: work.channel,
                    context: ContextId::new(progress.command.sg_context),
                }),
            );
            let span = progress.prepare(&memory);
            if progress.status.is_err() {
                let Some(event) = progress.event() else {
                    return StepOutcome::Complete(Err(crate::Error::Routing));
                };
                return StepOutcome::Complete(Err(context.report(&event)));
            }
            let Some((source, destination, length)) = span else {
                return StepOutcome::InProgress;
            };
            let chunk = Chunk {
                work,
                source,
                destination,
                length,
                source_context: progress.command.source_context,
                destination_context: progress.command.destination_context,
            };
            StepOutcome::Complete(Ok(Some(chunk)))
        })
    }
}
