use hw_model_pipeline::{RunError, Stage, StepOutcome, StepResult};

#[derive(Clone, Copy, Debug, Default)]
pub(super) enum Reply {
    #[default]
    Complete,
    InProgress,
    Failure,
    Exhausted,
}

impl Reply {
    const fn outcome(self, input: u32) -> StepResult<u32, Fault> {
        match self {
            Self::Complete => Ok(StepOutcome::Complete(Ok(input + 1))),
            Self::InProgress => Ok(StepOutcome::InProgress),
            Self::Failure => Ok(StepOutcome::Complete(Err(Fault))),
            Self::Exhausted => Err(RunError::Exhausted),
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub(super) struct Fault;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Call {
    Prepare(u32),
    Effect(u32),
}

#[derive(Default)]
pub(super) struct Context {
    pub calls: Vec<Call>,
    pub effect_reply: Reply,
}

#[derive(Debug, Default)]
pub(super) struct Prepare {
    reply: Reply,
    pending: Option<u32>,
}

impl Prepare {
    pub(super) const fn new(reply: Reply) -> Self {
        Self {
            reply,
            pending: None,
        }
    }
}

impl Stage<Context> for Prepare {
    type Input = u32;
    type Output = u32;
    type Error = Fault;

    fn step(&mut self, context: &mut Context, input: &mut Option<u32>) -> StepResult<u32, Fault> {
        if self.pending.is_none() {
            self.pending = input.take();
        }
        let Some(value) = self.pending else {
            return Ok(StepOutcome::InProgress);
        };
        context.calls.push(Call::Prepare(value));
        let result = self.reply.outcome(value);
        if matches!(result, Ok(StepOutcome::Complete(_))) {
            self.pending = None;
        }
        result
    }
}

#[derive(Debug, Default)]
pub(super) struct Effect {
    pending: Option<u32>,
}

impl Stage<Context> for Effect {
    type Input = u32;
    type Output = u32;
    type Error = Fault;

    fn step(&mut self, context: &mut Context, input: &mut Option<u32>) -> StepResult<u32, Fault> {
        if self.pending.is_none() {
            self.pending = input.take();
        }
        let Some(value) = self.pending else {
            return Ok(StepOutcome::InProgress);
        };
        context.calls.push(Call::Effect(value));
        let result = context.effect_reply.outcome(value);
        if matches!(result, Ok(StepOutcome::Complete(_))) {
            self.pending = None;
        }
        result
    }
}
