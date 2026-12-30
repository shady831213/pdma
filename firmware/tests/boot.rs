use pdma_firmware::{BootError, ManagementPort, Registers, boot};
use pdma_model_contract::{
    dma::{ChannelId, DmaControl, DmaDiscovery, DmaRegisters},
    hw_components::{
        firmware::{FirmwareBootError, FirmwareBootState, FirmwareBootValues, FirmwareRegisters},
        windows::WindowControl,
    },
};

const MAP: Registers = Registers {
    dma: 0x1000,
    windows: 0x2000,
    contexts: 0x4000,
    firmware: 0x3000,
};

fn control(channel: usize) -> u32 {
    MAP.windows
        + (ChannelId::new(channel).window_control_offset().unwrap() + WindowControl::OPEN.offset())
            as u32
}

fn report() -> u32 {
    MAP.firmware + FirmwareRegisters::BOOT.offset() as u32
}

#[derive(Default)]
struct Bus {
    channels: u32,
    fail: Option<u32>,
    writes: Vec<(u32, u32)>,
}

impl ManagementPort for Bus {
    type Error = ();
    fn read(&mut self, address: u32) -> Result<u32, ()> {
        let discovery = MAP.dma
            + (DmaRegisters::DISCOVERY.offset() + DmaDiscovery::CHANNEL_NUM.offset()) as u32;
        if address != discovery || self.fail == Some(address) {
            return Err(());
        }
        Ok(self.channels)
    }
    fn write(&mut self, address: u32, value: u32) -> Result<(), ()> {
        if self.fail == Some(address) {
            return Err(());
        }
        self.writes.push((address, value));
        Ok(())
    }
}

#[test]
fn ready_follows_every_close_without_enabling_admin_writes() {
    for channels in 1..=8 {
        let mut bus = Bus {
            channels,
            ..Bus::default()
        };
        boot(&mut bus, MAP).unwrap();
        let mut expected: Vec<_> = (0..channels as usize).map(|id| (control(id), 0)).collect();
        let admin = DmaRegisters::new(channels as usize).unwrap().admin().base() as u32;
        expected.push((MAP.dma + admin + DmaControl::IRQ_ENABLE.offset() as u32, 1));
        expected.push((
            report(),
            FirmwareBootValues::default()
                .with_state(FirmwareBootState::Ready)
                .raw(),
        ));
        assert_eq!(bus.writes, expected);
    }
}

#[test]
fn a_failed_close_never_publishes_ready() {
    let mut bus = Bus {
        channels: 3,
        fail: Some(control(1)),
        ..Bus::default()
    };
    assert_eq!(boot(&mut bus, MAP), Err(BootError::WindowSetup));
    let failed = FirmwareBootValues::default()
        .with_state(FirmwareBootState::Failed)
        .with_error(FirmwareBootError::WindowSetup)
        .raw();
    assert_eq!(bus.writes, [(control(0), 0), (report(), failed)]);
}

#[test]
fn missing_boot_register_is_not_reported_as_success() {
    let mut bus = Bus {
        channels: 1,
        fail: Some(report()),
        ..Bus::default()
    };
    assert_eq!(boot(&mut bus, MAP), Err(BootError::Report));
}

#[test]
fn invalid_discovery_or_address_never_grants_access() {
    for (count, windows) in [(0, MAP.windows), (9, MAP.windows), (2, u32::MAX - 3)] {
        let mut bus = Bus {
            channels: count,
            ..Bus::default()
        };
        let registers = Registers { windows, ..MAP };
        assert_eq!(boot(&mut bus, registers), Err(BootError::WindowSetup));
        assert!(
            bus.writes
                .iter()
                .all(|&(address, _)| address == windows || address == report())
        );
    }
}
