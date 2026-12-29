#[cfg(test)]
mod tests;

use super::opcodes::{Branches, branches};
use super::{Candidate, Retire};
use crate::{CommandRequest, Completion, Dma, Error, Flow, Pipeline, RoundRobin};
use hw_model_pipeline::{
    Arbitrate, BranchError, FanIn, MapError, Stage, StepOutcome, Then, fan_in, map_error, then,
};
use pdma_model_contract::dma::ChannelId;
use std::convert::Infallible;

type TaskPath<S> = Then<
    MapError<Branches<S>, fn(BranchError<Infallible>) -> Error>,
    Retire,
    Vec<(usize, Flow<Completion>)>,
>;
type Commands<S> = FanIn<
    Candidate,
    Arbitrate<RoundRobin>,
    TaskPath<S>,
    (),
    Option<CommandRequest>,
    Option<CommandRequest>,
    (),
    Error,
>;
type Graph<S> = MapError<Commands<S>, fn(BranchError<Error>) -> Error>;

/// One finite admission-to-execution graph with DMA-local terminal error handling.
#[derive(Debug)]
pub struct Hardware<S = Pipeline> {
    graph: Graph<S>,
    count: usize,
    input: Option<Vec<()>>,
    busy: bool,
}

impl<S> Hardware<S> {
    pub(super) fn new(pipeline: S, count: usize) -> Self {
        let candidates = (0..count).map(|index| Candidate::new(ChannelId::new(index)));
        let arbitration = Arbitrate::snapshots(RoundRobin::default());
        // An opcode branch reports command failures in Flow. The only possible
        // outer failure here is a routing error.
        let task: TaskPath<S> = then(map_error(branches(pipeline), |_| Error::Routing), Retire);
        let commands = fan_in(candidates, arbitration, task);
        Self {
            graph: map_error(commands, Error::from),
            count,
            input: None,
            busy: false,
        }
    }
}

impl<M, SB, S> Stage<Dma<M, SB>> for Hardware<S>
where
    Graph<S>: Stage<Dma<M, SB>, Input = Vec<()>, Output = Vec<(usize, ())>, Error = Error>,
{
    type Input = ();
    type Output = ();
    type Error = Error;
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
