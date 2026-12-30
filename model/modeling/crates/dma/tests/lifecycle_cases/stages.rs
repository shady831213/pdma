use hw_model_pipeline::{Stage, StagePorts, StepOutcome};
use pdma_model_dma::{ChunkInput, ExecutionContext, Flow};
use std::{cell::Cell, rc::Rc};

pub(super) struct Stalled(
    pub(super) Option<Flow<ChunkInput>>,
    pub(super) Rc<Cell<usize>>,
);
impl StagePorts for Stalled {
    type Input = pdma_model_dma::Flow<ChunkInput>;
    type Output = Flow<pdma_model_dma::Completion>;
    type Error = std::convert::Infallible;
}

impl<M> Stage<ExecutionContext<'_, M>> for Stalled {
    fn step(
        &mut self,
        context: &mut ExecutionContext<'_, M>,
        input: &mut Option<Self::Input>,
    ) -> StepOutcome<Self::Output, Self::Error> {
        if self.0.is_none() {
            self.0 = input.take();
        }
        let Some(flow) = self.0.as_ref() else {
            return StepOutcome::InProgress;
        };
        self.1.set(self.1.get().max(1));
        match flow.lifecycle(context) {
            Ok(()) => StepOutcome::InProgress,
            Err(error) => {
                self.1.set(self.1.get() + 1);
                if self.1.get() == 2 {
                    return StepOutcome::InProgress;
                }
                self.0.take().map_or(StepOutcome::InProgress, |flow| {
                    StepOutcome::Complete(Ok(flow.stop(error)))
                })
            }
        }
    }
}

pub(super) struct PendingTail;
impl StagePorts for PendingTail {
    type Input = Flow<pdma_model_dma::Completion>;
    type Output = Flow<pdma_model_dma::Completion>;
    type Error = std::convert::Infallible;
}

impl<M> Stage<ExecutionContext<'_, M>> for PendingTail {
    fn step(
        &mut self,
        _: &mut ExecutionContext<'_, M>,
        _: &mut Option<Self::Input>,
    ) -> StepOutcome<Self::Output, Self::Error> {
        StepOutcome::InProgress
    }
}
