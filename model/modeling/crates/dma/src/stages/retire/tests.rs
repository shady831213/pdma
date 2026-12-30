use pdma_model_contract::dma::{
    ChannelBlock, ChannelConfiguration, ChannelId, ChannelRegisters, Command, CommandRegisters,
    CopyCommandDestinationValues, CopyCommandSourceValues, EventRegisters, LinearEndpoint,
};

use crate::{Dma, Error, PrepareChunk, ReadCopy, WriteCopy};
mod collection;
mod identity;
use hw_model_io::memory::{MemoryAccess, MemoryAlignment};
use hw_model_io::memory::{MemoryRegion, SharedMemory};
use hw_model_pipeline::{Operation, StepOutcome, Then};

type TestResult<T = ()> = Result<T, Box<dyn std::error::Error>>;

fn queued_channel(channel: ChannelId) -> TestResult<Dma<SharedMemory>> {
    let memory = SharedMemory::new();
    memory.add_regions(&[MemoryRegion::try_new(
        0x1000.into(),
        0x1000,
        MemoryAlignment::ONE,
    )?])?;
    let command = Command::Copy(pdma_model_contract::dma::CopyCommand {
        id: 17,
        copy_length: 4,
        sg_context: 0,
        source: CopyCommandSourceValues::Linear(LinearEndpoint {
            address: 0x1200,
            offset: 0,
        }),
        destination: CopyCommandDestinationValues::Linear(LinearEndpoint {
            address: 0x1300,
            offset: 0,
        }),
        ..pdma_model_contract::dma::CopyCommand::ZERO
    });
    memory.write(0x1000.into(), MemoryAlignment::ONE, &command.to_bytes()?)?;
    memory.write(0x1200.into(), MemoryAlignment::ONE, &[1, 3, 5, 7])?;
    let mut dma = Dma::new(memory, 2)?;
    configure_channel(&mut dma, channel)?;
    Ok(dma)
}

fn configure_channel(dma: &mut Dma<SharedMemory>, channel: ChannelId) -> TestResult {
    let base = channel.register_offset(2).ok_or("channel")?;
    for (offset, address) in [
        (ChannelBlock::COMMAND.offset(), 0x1000_u64),
        (ChannelBlock::EVENT.offset(), 0x1100),
    ] {
        dma.write(base + offset, &address.to_le_bytes())?;
    }
    for (offset, value) in [
        (
            ChannelBlock::COMMAND.offset() + CommandRegisters::CAPACITY.offset(),
            2_u32,
        ),
        (
            ChannelBlock::EVENT.offset() + EventRegisters::CAPACITY.offset(),
            2,
        ),
        (
            ChannelBlock::CONTROL.offset()
                + ChannelRegisters::CONFIG.offset()
                + ChannelConfiguration::ENABLE.offset(),
            1,
        ),
        (
            ChannelBlock::COMMAND.offset() + CommandRegisters::PRODUCER.offset(),
            1,
        ),
    ] {
        dma.write(base + offset, &value.to_le_bytes())?;
    }
    Ok(())
}

#[test]
fn wrong_report_owner_cannot_stop_or_publish_into_a_channel() -> TestResult {
    let mut dma = queued_channel(ChannelId::new(1))?;
    let request = dma.command_request(ChannelId::new(1))?;
    let StepOutcome::Complete(Ok(fetched)) =
        Operation::new(request).step(&mut crate::Fetch, &mut dma)?
    else {
        return Err("fetch required".into());
    };
    let work = fetched.work.ok_or("owner")?;
    let event = pdma_model_contract::dma::Event {
        id: 17,
        code: pdma_model_contract::dma::EventCode::ReadError,
        info: pdma_model_contract::dma::EventInfoValues::ReadError(
            pdma_model_contract::dma::ErrorInfo { bytes_completed: 0 },
        ),
    };
    let channel = dma.channels.first_mut().ok_or("channel")?;
    assert_eq!(channel.report(work, &event, &dma.memory), Error::Routing);
    assert!(!channel.halted());
    assert_eq!(channel.event.pointers().producer, 0);
    Ok(())
}

#[test]
fn stall_after_consuming_flow_keeps_residency_until_tail_cleanup() -> TestResult {
    use crate::{ExecutionContext, Flow};
    use hw_model_pipeline::{Stage, StagePorts};
    use std::convert::Infallible;

    struct StalledTail {
        pending: Option<Flow<crate::Completion>>,
        entered: std::rc::Rc<std::cell::Cell<bool>>,
    }
    impl StagePorts for StalledTail {
        type Input = Flow<crate::Completion>;
        type Output = Flow<crate::Completion>;
        type Error = Infallible;
    }

    impl<M, SB> Stage<ExecutionContext<'_, M, SB>> for StalledTail {
        fn step(
            &mut self,
            context: &mut ExecutionContext<'_, M, SB>,
            input: &mut Option<Self::Input>,
        ) -> StepOutcome<Self::Output, Infallible> {
            if self.pending.is_none() {
                self.pending = input.take();
            }
            let Some(pending) = self.pending.as_ref() else {
                return StepOutcome::InProgress;
            };
            if !self.entered.replace(true) {
                return StepOutcome::InProgress;
            }
            let error = pending.lifecycle(context).err();
            let Some(output) = self.pending.take() else {
                return StepOutcome::InProgress;
            };
            StepOutcome::Complete(Ok(match error {
                Some(error) => output.stop(error),
                None => output,
            }))
        }
    }
    // Given: an ordinary copy followed by a tail that consumes its owned result.
    let mut dma = queued_channel(ChannelId::new(1))?;
    let pipeline = crate::CommandExecution::new(Then::new(
        Then::new(PrepareChunk::default(), ReadCopy::default()),
        WriteCopy::default(),
    ));
    let entered = std::rc::Rc::new(std::cell::Cell::new(false));
    let mut hardware = dma.hardware_with(Then::new(
        pipeline,
        StalledTail {
            pending: None,
            entered: std::rc::Rc::clone(&entered),
        },
    ));
    let mut operation = Operation::new(());
    // The post-execution tail accepts the owned Flow and stalls before retirement.
    for _ in 0..256 {
        assert_eq!(
            operation.step(&mut hardware, &mut dma)?,
            StepOutcome::InProgress
        );
        if entered.get() {
            break;
        }
    }
    assert!(entered.get());
    assert!(!operation.is_complete());
    assert!(dma.channels.get(1).ok_or("channel")?.resident.is_some());
    assert_eq!(
        dma.channels
            .get(1)
            .ok_or("channel")?
            .event
            .pointers()
            .producer,
        0
    );
    dma.request_reset();
    assert!(dma.resetting());
    for _ in 0..128 {
        if let StepOutcome::Complete(result) = operation.step(&mut hardware, &mut dma)? {
            result?;
            break;
        }
    }
    // Then: the same tail resumes cleanup and retirement acknowledges reset.
    assert!(operation.is_complete());
    assert!(!dma.resetting());
    let mut bytes = [0; 4];
    dma.memory
        .read(0x1300.into(), MemoryAlignment::ONE, &mut bytes)?;
    assert_eq!(bytes, [1, 3, 5, 7]);
    Ok(())
}

#[test]
fn invalid_chunk_reaches_retire_without_a_memory_effect_or_a_stranded_owner() -> TestResult {
    use crate::{Chunk, ExecutionContext, Flow};
    use hw_model_pipeline::{Stage, StagePorts};
    use std::convert::Infallible;

    struct Oversize;
    impl StagePorts for Oversize {
        type Input = Flow<Chunk>;
        type Output = Flow<Chunk>;
        type Error = Infallible;
    }

    impl<M, SB> Stage<ExecutionContext<'_, M, SB>> for Oversize {
        fn step(
            &mut self,
            _: &mut ExecutionContext<'_, M, SB>,
            input: &mut Option<Self::Input>,
        ) -> StepOutcome<Self::Output, Infallible> {
            let Some(mut flow) = input.take() else {
                return StepOutcome::InProgress;
            };
            if let Some(chunk) = flow.data_mut() {
                chunk.length = crate::COPY_CHUNK_BYTES + 1;
            }
            StepOutcome::Complete(Ok(flow))
        }
    }
    let mut dma = queued_channel(ChannelId::new(1))?;
    let chunks = Then::new(
        Then::new(PrepareChunk::default(), Oversize),
        Then::new(ReadCopy::default(), WriteCopy::default()),
    );
    let mut hardware = dma.hardware_with(crate::CommandExecution::new(chunks));
    let mut op = Operation::new(());
    for _ in 0..128 {
        if let StepOutcome::Complete(result) = op.step(&mut hardware, &mut dma)? {
            assert_eq!(result, Err(Error::Routing));
            break;
        }
    }
    assert!(op.is_complete());
    let channel = dma.channels.get(1).ok_or("channel")?;
    assert!(channel.resident.is_none());
    assert!(channel.work.is_none());
    assert_eq!(channel.event.pointers().producer, 0);
    let mut destination = [0; 4];
    dma.memory
        .read(0x1300.into(), MemoryAlignment::ONE, &mut destination)?;
    assert_eq!(destination, [0; 4]);
    Ok(())
}
