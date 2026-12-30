#[cfg(test)]
mod tests;

use super::opcodes::{Branches, branches};
use super::{Candidate, Retire};
use crate::{ChunkInput, Completion, Dma, Error, Flow, Pipeline, RoundRobin};
use hw_model_pipeline::{
    Arbitrate, FanIn, MapError, PipelineExt, Stage, StagePorts, StepOutcome, Then, fan_in,
};
use pdma_model_contract::dma::ChannelId;
use std::convert::Infallible;

type DmaErrors<S> = MapError<S, fn(<S as StagePorts>::Error) -> Error>;
type TaskPath<S> = Then<DmaErrors<Branches<S>>, Retire>;
type Commands<S> = FanIn<Candidate, Arbitrate<RoundRobin>, TaskPath<S>>;
type Graph<S> = DmaErrors<Commands<S>>;

/// One finite admission-to-execution graph with DMA-local terminal error handling.
#[derive(Debug)]
pub struct Hardware<S = Pipeline> {
    graph: Graph<S>,
    count: usize,
    input: Option<Vec<()>>,
    busy: bool,
}

impl<S> Hardware<S>
where
    S: StagePorts<Input = Flow<ChunkInput>, Output = Flow<Completion>, Error = Infallible>,
{
    pub(super) fn new(pipeline: S, count: usize) -> Self {
        let candidates = (0..count).map(|index| Candidate::new(ChannelId::new(index)));
        let arbitration = Arbitrate::snapshots(RoundRobin::default());
        // An opcode branch reports command failures in Flow. The only possible
        // outer failure here is a routing error.
        let opcodes: DmaErrors<_> = branches(pipeline).map_err(|_| Error::Routing);
        let commands = fan_in(candidates, arbitration, opcodes.then(Retire));
        Self {
            graph: commands.map_err(Error::from),
            count,
            input: None,
            busy: false,
        }
    }
}

impl<S> StagePorts for Hardware<S> {
    type Input = ();
    type Output = ();
    type Error = Error;
}

impl<M, SB, S> Stage<Dma<M, SB>> for Hardware<S>
where
    Graph<S>: Stage<Dma<M, SB>, Input = Vec<()>, Output = Vec<(usize, ())>, Error = Error>,
{
    fn step(&mut self, dma: &mut Dma<M, SB>, input: &mut Option<()>) -> StepOutcome<(), Error> {
        if !self.busy {
            if input.take().is_none() {
                return StepOutcome::InProgress;
            }
            self.input = Some(vec![(); self.count]);
            self.busy = true;
        }
        let result = self.graph.step(dma, &mut self.input);
        if matches!(result, StepOutcome::Complete(_)) {
            self.busy = false;
            self.input = None;
        }
        match result {
            StepOutcome::Complete(Err(Error::Reset | Error::Halted | Error::ChannelFatal(_))) => {
                StepOutcome::Complete(Ok(()))
            }
            StepOutcome::Complete(result) => StepOutcome::Complete(result.map(|_| ())),
            StepOutcome::InProgress => StepOutcome::InProgress,
        }
    }
}
