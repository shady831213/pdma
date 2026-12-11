use super::{client, control::rings, *};
use hw_model_io::memory::MemoryAddress;
use hw_model_io::memory::SharedMemoryAllocator;
use pdma_model_contract::dma::{ChannelAdmin, ChannelId, DmaControl, DmaDiscovery, DmaRegisters};
use pdma_model_contract::memory::FunctionId;
use pdma_model_host::Management;
use std::time::Duration;

#[tokio::test]
async fn admin_write_enable_only_gates_admin_writes_to_mapped_work_registers() {
    use super::super::ManagementBus;
    use pdma_model_contract::dma::{ChannelBlock, CommandRegisters};
    let (system, host) = Managed::with_channels(SharedMemory::new(), 2).unwrap();
    let admin = ManagementBus(Arc::clone(&system.shared));
    let addresses = host.bus.addresses();
    let layout = DmaRegisters::new(2).unwrap();
    let base = addresses.dma
        + u32::try_from(
            layout.channels().offset(0).unwrap()
                + ChannelBlock::COMMAND.offset()
                + CommandRegisters::BASE.offset(),
        )
        .unwrap();
    // Grant work access, then program a value through its actual owner.
    admin
        .write(addresses.windows, &1u32.to_le_bytes())
        .await
        .unwrap();
    host.bus
        .write(base, &0x1000u64.to_le_bytes())
        .await
        .unwrap();
    let mut bytes = [0xa5; 8];
    admin.read(base, &mut bytes).await.unwrap();
    assert_eq!(u64::from_le_bytes(bytes), 0x1000);
    assert!(matches!(
        admin.write(base, &0x2000u64.to_le_bytes()).await,
        Err(AccessError::Downstream(pdma_model_dma::Error::Access))
    ));
    host.bus.read(base, &mut bytes).await.unwrap();
    assert_eq!(u64::from_le_bytes(bytes), 0x1000);
    let enable = addresses.firmware
        + u32::try_from(
            pdma_model_contract::hw_components::firmware::FirmwareRegisters::WORK_WRITE_ENABLE
                .offset(),
        )
        .unwrap();
    for enabled in [false, true, false] {
        admin
            .write(enable, &u32::from(enabled).to_le_bytes())
            .await
            .unwrap();
        let expected = if enabled { 0x2000_u64 } else { 0x1000 };
        host.bus
            .write(base, &0x1000_u64.to_le_bytes())
            .await
            .unwrap();
        let write = admin.write(base, &0x2000_u64.to_le_bytes()).await;
        if enabled {
            write.unwrap();
        } else {
            assert!(matches!(
                write,
                Err(AccessError::Downstream(pdma_model_dma::Error::Access))
            ));
        }
        admin.read(base, &mut bytes).await.unwrap();
        assert_eq!(u64::from_le_bytes(bytes), expected);
        host.bus.read(base, &mut bytes).await.unwrap();
        assert_eq!(u64::from_le_bytes(bytes), expected);
        let padding =
            addresses.dma + u32::try_from(layout.channels().offset(1).unwrap() - 4).unwrap();
        assert!(matches!(
            admin.write(padding, &[0; 4]).await,
            Err(AccessError::Downstream(pdma_model_dma::Error::Unmapped))
        ));
    }
    // Both ports can still discover the hardware population.
    for port_result in [
        admin.read(addresses.dma, &mut bytes[..4]).await,
        host.bus.read(addresses.dma, &mut bytes[4..]).await,
    ] {
        port_result.unwrap();
    }
    assert_eq!(bytes[..4], 2u32.to_le_bytes());
    assert_eq!(bytes[4..], 2u32.to_le_bytes());
}

#[tokio::test]
async fn granting_data_never_exposes_global_or_channel_administration() {
    // Given: two channels behind real managed runtime permissions.
    let allocator = SharedMemoryAllocator::new(
        Arc::new(SharedMemory::new()),
        MemoryAddress::new(0x1000),
        64 * 1024,
    )
    .expect("valid test heap");
    let (system, host) = Managed::with_channels(allocator.memory_access(), 2).unwrap();
    let program = client::run(host.runtime, async |interrupt| {
        let mut management = Management::setup(
            host.bus.clone(),
            allocator.memory_access(),
            client::config(rings(&allocator).unwrap(), &interrupt),
        )
        .await
        .unwrap();
        let id = management
            .acquire_channel(FunctionId::new(0))
            .await
            .unwrap();
        // When: a granted Host attempts every administrative reset and global control.
        for offset in [
            (pdma_model_contract::dma::DmaDiscovery::EXTENT
                + pdma_model_contract::dma::DmaAdmin::CONTROL.offset())
                + DmaControl::RESET.offset(),
            (pdma_model_contract::dma::DmaDiscovery::EXTENT
                + pdma_model_contract::dma::DmaAdmin::CONTROL.offset())
                + DmaControl::IRQ_ENABLE.offset(),
            id.admin_offset(2).unwrap() + ChannelAdmin::RESET.offset(),
            ChannelId::new(1).admin_offset(2).unwrap() + ChannelAdmin::RESET.offset(),
        ] {
            let mut bytes = [0xa5; 4];
            let address = u32::try_from(offset).unwrap();
            assert!(matches!(
                host.bus.read(address, &mut bytes).await,
                Err(AccessError::Denied)
            ));
            assert!(matches!(
                host.bus.write(address, &1_u32.to_le_bytes()).await,
                Err(AccessError::Denied)
            ));
            assert_eq!(bytes, [0xa5; 4]);
        }
        // Then: discovery and granted data remain usable, but the peer stays closed.
        let discovery =
            u32::try_from(DmaRegisters::DISCOVERY.offset() + DmaDiscovery::CHANNEL_NUM.offset())
                .unwrap();
        let mut count = [0; 4];
        host.bus.read(discovery, &mut count).await.unwrap();
        assert_eq!(u32::from_le_bytes(count), 2);
        assert!(matches!(
            host.bus.write(discovery, &9_u32.to_le_bytes()).await,
            Err(AccessError::Denied)
        ));
        host.bus
            .read(
                u32::try_from(id.register_offset(2).unwrap()).unwrap(),
                &mut [0; 8],
            )
            .await
            .unwrap();
        assert!(matches!(
            host.bus
                .read(
                    u32::try_from(ChannelId::new(1).register_offset(2).unwrap()).unwrap(),
                    &mut [0; 8]
                )
                .await,
            Err(AccessError::Closed)
        ));
    });
    tokio::time::timeout(Duration::from_secs(3), system.run_until(Box::pin(program)))
        .await
        .unwrap()
        .unwrap();
}

#[test]
fn platform_rejects_overlapping_and_unaligned_apertures() {
    // Given: the platform's explicit address map.
    let base = crate::harness::runtime::platform::ADDRESSES;
    // When: any management block aliases DMA or violates its schema alignment.
    for addresses in [
        pdma_model_software::control::ManagementAddresses {
            control: base.dma,
            ..base
        },
        pdma_model_software::control::ManagementAddresses {
            firmware: base.windows,
            ..base
        },
        pdma_model_software::control::ManagementAddresses {
            windows: base.windows + 1,
            ..base
        },
        pdma_model_software::control::ManagementAddresses {
            dma: u32::MAX - 7,
            ..base
        },
    ] {
        let result = Managed::with_addresses(SharedMemory::new(), 2, addresses);
        // Then: no ambiguous platform assembly is created.
        assert!(result.is_err());
    }
}
