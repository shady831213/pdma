use crate::{
    COPY_CHUNK_BYTES, Chunk, Completion, Error, ExecutionContext, Flow, MemoryFailure, Payload,
    SelectedResources,
};
use hw_model_io::memory::{MemoryAccess, MemoryAlignment};
use hw_model_pipeline::{Stage, StagePorts, StepOutcome};
use pdma_model_contract::dma::EventCode;

/// Reads a concrete bounded chunk and transfers its bytes to the next stage.
#[derive(Debug, Default)]
pub struct ReadCopy {
    state: Option<Flow<Chunk>>,
}

impl StagePorts for ReadCopy {
    type Input = Flow<Chunk>;
    type Output = Flow<Payload>;
    type Error = std::convert::Infallible;
}

impl<M: MemoryAccess<SB>, SB> Stage<ExecutionContext<'_, M, SB>> for ReadCopy
where
    M::Error: Into<MemoryFailure>,
{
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
            if state.is_none() {
                match context.checkpoint_ready() {
                    Ok(true) => {
                        *state = context
                            .selected
                            .work
                            .as_mut()
                            .and_then(|accepted| accepted.unread.take());
                    }
                    Ok(false) => {}
                    Err(error) => {
                        return StepOutcome::Complete(Err(error));
                    }
                }
            }
            let Some(chunk) = state.as_ref() else {
                return StepOutcome::Complete(Ok(None));
            };
            match context.ready(chunk.work) {
                Ok(true) => {}
                Ok(false) => return StepOutcome::InProgress,
                Err(error) => {
                    return StepOutcome::Complete(Err(error));
                }
            }
            let Some(chunk) = state.take() else {
                return StepOutcome::Complete(Err(Error::Routing));
            };
            StepOutcome::Complete(read_chunk(context, chunk))
        })
    }
}

fn read_chunk<M: MemoryAccess<SB>, SB>(
    context: &mut SelectedResources<'_, M, SB>,
    chunk: Chunk,
) -> Result<Option<Payload>, Error>
where
    M::Error: Into<MemoryFailure>,
{
    let mut bytes = [0; COPY_CHUNK_BYTES];
    if !chunk.is_empty() {
        let output = bytes.get_mut(..chunk.length).ok_or(Error::Routing)?;
        let work = chunk.work;
        if let Err(error) = context.memory_for(work, chunk.source_context).read(
            chunk.source,
            MemoryAlignment::ONE,
            output,
        ) {
            let accepted = context.selected.work.as_mut().ok_or(Error::Routing)?;
            match error.into() {
                MemoryFailure::PageFault { .. } => {
                    accepted.unread = Some(chunk);
                    context.park(work)?;
                    return Ok(None);
                }
                MemoryFailure::Access => {
                    let progress = accepted.progress.as_ref().ok_or(Error::Routing)?;
                    let event = progress.event_with(EventCode::ReadError);
                    return Err(context.report(&event));
                }
            }
        }
    }
    Ok(Some(Payload { chunk, bytes }))
}

/// Consumes actual payload bytes and commits traversal only after a successful write.
#[derive(Debug, Default)]
pub struct WriteCopy {
    state: Option<Flow<Payload>>,
}

impl StagePorts for WriteCopy {
    type Input = Flow<Payload>;
    type Output = Flow<Completion>;
    type Error = std::convert::Infallible;
}

impl<M: MemoryAccess<SB>, SB> Stage<ExecutionContext<'_, M, SB>> for WriteCopy
where
    M::Error: Into<MemoryFailure>,
{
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
            if state.is_none() {
                match context.checkpoint_ready() {
                    Ok(true) => {
                        *state = context
                            .selected
                            .work
                            .as_mut()
                            .and_then(|accepted| accepted.payload.take())
                            .map(|payload| *payload);
                    }
                    Ok(false) => {}
                    Err(error) => {
                        return StepOutcome::Complete(Err(error));
                    }
                }
            }
            let Some(payload) = state.as_ref() else {
                return StepOutcome::Complete(Ok(None));
            };
            let work = payload.chunk.work;
            match context.ready(work) {
                Ok(true) => {}
                Ok(false) => return StepOutcome::InProgress,
                Err(error) => {
                    return StepOutcome::Complete(Err(error));
                }
            }
            let Some(payload) = state.take() else {
                return StepOutcome::Complete(Err(Error::Routing));
            };
            StepOutcome::Complete(write_chunk(context, payload))
        })
    }
}

fn write_chunk<M: MemoryAccess<SB>, SB>(
    context: &mut SelectedResources<'_, M, SB>,
    payload: Payload,
) -> Result<Option<Completion>, Error>
where
    M::Error: Into<MemoryFailure>,
{
    let work = payload.chunk.work;
    let memory = (!payload.chunk.is_empty())
        .then(|| context.memory_for(work, payload.chunk.destination_context));
    let accepted = context.selected.work.as_mut().ok_or(Error::Routing)?;
    let progress = accepted.progress.as_mut().ok_or(Error::Routing)?;
    if let Some(memory) = memory {
        match memory.write(
            payload.chunk.destination,
            MemoryAlignment::ONE,
            payload.bytes()?,
        ) {
            Ok(()) => progress.commit(payload.chunk.length)?,
            Err(error) => match error.into() {
                MemoryFailure::PageFault { .. } => {
                    accepted.payload = Some(Box::new(payload));
                    context.park(work)?;
                    return Ok(None);
                }
                MemoryFailure::Access => {
                    let event = progress.event_with(EventCode::WriteError);
                    return Err(context.report(&event));
                }
            },
        }
    }
    Ok((progress.remaining == 0).then_some(Completion { work }))
}
