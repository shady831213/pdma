//! Trusted bring-up with the Host window closed, through real management MMIO.
use super::super::{Driver, ManagementBus};
use super::{Managed, control::ring};
use hw_model_io::memory::{MemoryAccess, MemoryAlignment, SharedMemory, SharedMemoryAllocator};
use hw_model_io::register::RegisterAccess;
use hw_model_pipeline::{AsyncExecutor, HardwareDriver};
use pdma_model_contract::dma::{
    ChannelId, Command, CopyCommand, CopyCommandDestinationValues, CopyCommandSourceValues, Event,
    LinearEndpoint, WordTarget, WordTargetWidth, WordWrite,
};
use pdma_model_contract::hw_components::firmware::FirmwareRegisters;
use pdma_model_software::dma::{Channel, ChannelConfig, ChannelControl, CompletionWord, Rings};
use std::{sync::Arc, time::Duration};

#[tokio::test]
async fn firmware_runs_copy_and_fence_without_opening_a_host_window() {
    let allocator =
        SharedMemoryAllocator::new(Arc::new(SharedMemory::new()), 0x1000.into(), 64 * 1024)
            .unwrap();
    let memory = allocator.memory_access();
    let (system, host) = Managed::new(memory.clone()).unwrap();
    let addresses = host.bus.addresses();
    let enable =
        addresses.firmware + u32::try_from(FirmwareRegisters::WORK_WRITE_ENABLE.offset()).unwrap();
    let admin = ManagementBus(Arc::clone(&system.shared));
    let channel_bus = ManagementBus(Arc::clone(&system.shared));
    let id = ChannelId::new(0);
    let word = allocator
        .allocate(8, MemoryAlignment::try_new(8).unwrap())
        .unwrap();
    let source = allocator.allocate(4, MemoryAlignment::ONE).unwrap();
    let dest = allocator.allocate(4, MemoryAlignment::ONE).unwrap();
    memory.write(source, MemoryAlignment::ONE, b"pdma").unwrap();
    memory.write(dest, MemoryAlignment::ONE, &[0; 4]).unwrap();
    memory.write(word, MemoryAlignment::ONE, &[0; 8]).unwrap();

    let program = async {
        admin.write(enable, &1_u32.to_le_bytes()).await.unwrap();
        let mut channel = Channel::setup_at(
            channel_bus,
            memory.clone(),
            ChannelConfig {
                id,
                rings: Rings {
                    command: ring::<Command>(&allocator).unwrap(),
                    event: ring::<Event>(&allocator).unwrap(),
                },
            },
            addresses.dma,
        )
        .await
        .unwrap();
        channel
            .submit(Command::Copy(CopyCommand {
                id: 1,
                copy_length: 4,
                source: CopyCommandSourceValues::Linear(LinearEndpoint {
                    address: source.raw(),
                    offset: 0,
                }),
                destination: CopyCommandDestinationValues::Linear(LinearEndpoint {
                    address: dest.raw(),
                    offset: 0,
                }),
                ..CopyCommand::ZERO
            }))
            .await
            .unwrap();
        let fence = CompletionWord(WordWrite {
            target: WordTarget {
                address: word.raw(),
                context: 0,
                width: WordTargetWidth::Bits64,
            },
            value: 2,
        });
        channel.submit(fence.command(2)).await.unwrap();
        while !fence.is_complete(&memory).unwrap() {
            tokio::task::yield_now().await;
        }
        let mut value = [0; 4];
        memory.read(dest, MemoryAlignment::ONE, &mut value).unwrap();
        assert_eq!(&value, b"pdma");
        channel.reset().await.unwrap();
        admin.read(enable, &mut value).await.unwrap();
        assert_eq!(u32::from_le_bytes(value), 1);
        let controls = ChannelControl::discover(&admin, id).await.unwrap();
        controls.reset_dma(&admin).await.unwrap();
        admin.read(enable, &mut value).await.unwrap();
        assert_eq!(u32::from_le_bytes(value), 1);
        admin.write(enable, &0_u32.to_le_bytes()).await.unwrap();
        host.bus
            .read(super::WINDOW_STATUS_BASE, &mut value)
            .await
            .unwrap();
        assert_eq!(u32::from_le_bytes(value), 0);
    };
    let driver = AsyncExecutor::new(Driver(system.shared));
    let mut pipeline = system.hardware;
    let mut hardware = HardwareDriver::new();
    tokio::time::timeout(Duration::from_secs(5), async {
        tokio::select! {
            result = driver.drive(pipeline.as_mut(), &mut hardware) => panic!("DMA stopped: {result:?}"),
            () = program => {}
        }
    }).await.unwrap();
}
