use super::*;
use hw_model_pipeline::{RunError, Stage};
use pdma_model_contract::dma::ChannelId;
use pdma_model_dma::{ChunkInput, Error, ExecutionContext, Pipeline};

struct PeerFailure {
    pipeline: Pipeline,
    stall: bool,
    entered: std::rc::Rc<std::cell::Cell<bool>>,
}

impl Stage<ExecutionContext<'_, Paged>> for PeerFailure {
    type Input = pdma_model_dma::Flow<ChunkInput>;
    type Output = pdma_model_dma::Flow<pdma_model_dma::Completion>;
    type Error = std::convert::Infallible;
    fn step(
        &mut self,
        device: &mut ExecutionContext<'_, Paged>,
        input: &mut Option<Self::Input>,
    ) -> StepOutcome<Self::Output, Self::Error> {
        if self.stall
            && input
                .as_ref()
                .is_some_and(|flow| flow.lifecycle(device).is_err())
        {
            self.stall = false;
            return input.take().map_or(StepOutcome::InProgress, |flow| {
                StepOutcome::Complete(Ok(flow.stop(Error::Reset)))
            });
        }
        if input
            .as_ref()
            .and_then(pdma_model_dma::Flow::data)
            .is_some_and(|work| work.channel() == ChannelId::new(1))
        {
            if self.stall {
                self.entered.set(true);
                StepOutcome::InProgress
            } else {
                input.take().map_or(StepOutcome::InProgress, |flow| {
                    StepOutcome::Complete(Ok(flow.stop(Error::Routing)))
                })
            }
        } else {
            self.pipeline.step(device, input)
        }
    }
}

#[test]
fn peer_failure_or_backpressure_preserves_parked_hardware_until_reset() -> TestResult {
    for stall in [false, true] {
        // Given: one faulted channel and a peer whose custom pipeline will stop or stall.
        let (mut device, _, _) = super::peers::pair()?;
        let pipeline = crate::support::chunk_pipeline();
        let entered = std::rc::Rc::new(std::cell::Cell::new(false));
        let mut engine = device.hardware_with(PeerFailure {
            pipeline,
            stall,
            entered: std::rc::Rc::clone(&entered),
        });
        let mut state = Operation::new(());
        let mut terminal = None;
        for _ in 0..512 {
            match state.step(&mut engine, &mut device) {
                Ok(StepOutcome::InProgress) if !entered.get() => {}
                Ok(StepOutcome::Complete(Ok(()))) => {
                    state = Operation::new(());
                }
                result => {
                    terminal = Some(result);
                    break;
                }
            }
        }
        assert_eq!(fault_status(&mut device)?, 1);
        assert_eq!(device.memory.faults.get(), 1);
        // When: the peer stops or stalls and software requests explicit channel resets.
        if stall {
            assert_eq!(terminal, Some(Ok(StepOutcome::InProgress)));
            assert!(entered.get());
            assert_eq!(
                state.step(&mut engine, &mut device)?,
                StepOutcome::InProgress
            );
        } else {
            assert_eq!(
                terminal,
                Some(Ok(StepOutcome::Complete(Err(Error::Routing))))
            );
            assert_eq!(
                state.step(&mut engine, &mut device),
                Err(RunError::Exhausted)
            );
        }
        for index in 0..2 {
            let reset = ChannelId::new(index).admin_offset(2).ok_or("reset")?;
            device.write(reset, &1_u32.to_le_bytes())?;
        }
        if stall {
            assert!(!state.is_complete());
            for _ in 0..128 {
                if let StepOutcome::Complete(result) = state.step(&mut engine, &mut device)? {
                    assert_eq!(result, Ok(()));
                    break;
                }
            }
            assert!(state.is_complete());
        }
        let mut cleanup = device.hardware();
        let mut operation = hw_model_pipeline::HardwareDriver::new();
        for _ in 0..128 {
            let _ = operation.step(&mut cleanup, &mut device)?;
        }
        // Then: reset retires the original continuation and leaves parked peer effects unchanged.
        for index in 0..2 {
            assert_eq!(
                read_word(
                    &mut device,
                    ChannelId::new(index).admin_offset(2).ok_or("reset")?
                )?,
                0
            );
        }
        assert_eq!(fault_status(&mut device)?, 0);
        assert_eq!(device.memory.faults.get(), 1);
        assert_eq!(
            read_word(&mut device, EVENT + EventRegisters::PRODUCER.offset())?,
            0
        );
    }
    Ok(())
}
