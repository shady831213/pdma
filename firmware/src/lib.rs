//! Managed PDMA boot policy for a platform-supplied management port.
#![no_std]
#![forbid(unsafe_code)]

mod control;
pub mod layout;

pub use control::{Control, ControlError};
use layout::{
    ChannelWindowBlock, ChannelWindowRegisters, DmaDiscovery, FirmwareBoot, FirmwareBootError,
    FirmwareBootState, FirmwareRegisters, Switch, WindowControl,
};

/// Maximum channel population of the reference DMA.
pub const MAX_CHANNELS: u32 = 8;

/// Byte addresses assigned by the integration platform.
#[derive(Clone, Copy)]
pub struct Registers {
    pub dma: u32,
    pub windows: u32,
    pub contexts: u32,
    pub firmware: u32,
}

/// Synchronous, ordered device and shared-memory word accesses. A failed write must not be retried implicitly.
pub trait ManagementPort {
    type Error;
    fn read(&mut self, address: u32) -> Result<u32, Self::Error>;
    fn write(&mut self, address: u32, value: u32) -> Result<(), Self::Error>;
}

/// Initialize a fresh subsystem and report the result to the PF.
pub fn boot(port: &mut impl ManagementPort, registers: Registers) -> Result<u32, BootError> {
    let report = registers
        .firmware
        .checked_add(FirmwareRegisters::BOOT_OFFSET)
        .ok_or(BootError::Report)?;
    let result = registers.close_windows(port).and_then(|count| {
        let enable = registers
            .dma_control(layout::DmaControl::IRQ_ENABLE_OFFSET)
            .ok_or(BootError::WindowSetup)?;
        port.write(enable, Switch::default().with_enabled(true).0)
            .map_err(|_| BootError::WindowSetup)?;
        Ok(count)
    });
    let value = if result.is_ok() {
        FirmwareBoot::default().with_state(FirmwareBootState::READY)
    } else {
        FirmwareBoot::default()
            .with_state(FirmwareBootState::FAILED)
            .with_error(FirmwareBootError::WINDOW_SETUP)
    };
    port.write(report, value.0).map_err(|_| BootError::Report)?;
    result
}

impl Registers {
    /// Byte address within the generated global DMA control block.
    pub fn dma_control(self, offset: u32) -> Option<u32> {
        if offset >= layout::DmaControl::SIZE || !offset.is_multiple_of(4) {
            return None;
        }
        self.dma
            .checked_add(layout::ADMIN_OFFSET + layout::DmaAdmin::CONTROL_OFFSET)?
            .checked_add(offset)
    }

    /// Admin reset word for a hardware channel. Check discovery before use.
    pub fn channel_reset(self, index: u32) -> Option<u32> {
        let offset = index.checked_mul(layout::DmaAdmin::CHANNELS_STRIDE)?;
        self.dma
            .checked_add(layout::ADMIN_OFFSET + layout::DmaAdmin::CHANNELS_OFFSET)?
            .checked_add(offset)?
            .checked_add(layout::ChannelAdmin::RESET_OFFSET)
    }

    fn window_control(self, index: u32) -> Option<u32> {
        let offset = index.checked_mul(ChannelWindowRegisters::WINDOWS_STRIDE)?;
        let window = self
            .windows
            .checked_add(ChannelWindowRegisters::WINDOWS_OFFSET)?
            .checked_add(offset)?;
        window.checked_add(ChannelWindowRegisters::WINDOWS_STRIDE - 1)?;
        window.checked_add(ChannelWindowBlock::CONTROL_OFFSET)
    }

    fn close_windows(self, port: &mut impl ManagementPort) -> Result<u32, BootError> {
        let address = self
            .dma
            .checked_add(layout::DISCOVERY_OFFSET + DmaDiscovery::CHANNEL_NUM_OFFSET)
            .ok_or(BootError::WindowSetup)?;
        let count = port.read(address).map_err(|_| BootError::WindowSetup)?;
        if !(1..=MAX_CHANNELS).contains(&count) {
            return Err(BootError::WindowSetup);
        }
        for index in 0..count {
            let base = self.window_control(index).ok_or(BootError::WindowSetup)?;
            port.write(
                base + WindowControl::OPEN_OFFSET,
                Switch::default().with_enabled(false).0,
            )
            .map_err(|_| BootError::WindowSetup)?;
        }
        Ok(count)
    }
}

/// Failure to initialize or to deliver the boot report.
#[derive(Debug, PartialEq, Eq)]
pub enum BootError {
    WindowSetup,
    Report,
}
