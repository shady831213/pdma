use std::convert::Infallible;

use hw_model_pipeline::{RunError, Stage, StepOutcome, StepResult};

#[derive(Debug)]
pub struct Request {
    pub id: u64,
    pub bytes: Vec<u8>,
}

#[derive(Debug)]
pub struct Decoded {
    id: u64,
    bytes: Vec<u8>,
}

#[derive(Debug)]
pub struct Executed {
    id: u64,
    result: Result<Vec<u8>, Overflow>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Response {
    pub id: u64,
    pub result: Result<u32, Overflow>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Overflow;

#[derive(Clone, Debug, Default)]
pub struct Environment {
    pub writable: bool,
    pub accepted: Vec<u64>,
    pub executed: Vec<u64>,
    pub responses: Vec<u64>,
}

#[derive(Debug)]
pub struct Decode;

#[derive(Debug)]
pub struct Compute {
    pub factor: u8,
}

#[derive(Debug)]
pub struct Publish;

impl Stage<Environment> for Decode {
    type Input = Request;
    type Output = Decoded;
    type Error = Infallible;

    fn step(
        &mut self,
        environment: &mut Environment,
        state: &mut Option<Self::Input>,
    ) -> StepResult<Decoded, Infallible> {
        let Some(Request { id, bytes }) = state.take() else {
            return Err(RunError::Exhausted);
        };
        environment.accepted.push(id);
        Ok(StepOutcome::Complete(Ok(Decoded { id, bytes })))
    }
}

impl Stage<Environment> for Compute {
    type Input = Decoded;
    type Output = Executed;
    type Error = Infallible;

    fn step(
        &mut self,
        environment: &mut Environment,
        state: &mut Option<Self::Input>,
    ) -> StepResult<Executed, Infallible> {
        let Some(Decoded { id, bytes }) = state.take() else {
            return Err(RunError::Exhausted);
        };
        environment.executed.push(id);
        let result = bytes
            .into_iter()
            .map(|byte| byte.checked_mul(self.factor).ok_or(Overflow))
            .collect();
        Ok(StepOutcome::Complete(Ok(Executed { id, result })))
    }
}

impl Stage<Environment> for Publish {
    type Input = Executed;
    type Output = Response;
    type Error = Infallible;

    fn step(
        &mut self,
        environment: &mut Environment,
        state: &mut Option<Self::Input>,
    ) -> StepResult<Response, Infallible> {
        if !environment.writable {
            return Ok(StepOutcome::InProgress);
        }
        let Some(Executed { id, result }) = state.take() else {
            return Err(RunError::Exhausted);
        };
        environment.responses.push(id);
        Ok(StepOutcome::Complete(Ok(Response {
            id,
            result: result.map(|bytes| bytes.into_iter().map(u32::from).sum()),
        })))
    }
}
