//! PF-only acquisition on the reference platform. Interrupts are hints.
//! Every wake drains published requests until the response ring fills.
mod ring;
use crate::{
    ManagementPort, Registers,
    layout::{
        ContextAttributeRegisters, ContextAttributesAddressSpace, ControlConfiguration,
        ControlNotificationRegisters, ControlRegisters, ControlRequest, ControlRequestOpcode,
        ControlResponse, ControlResponseStatus as Status, Switch, WindowControl,
    },
};
use core::ops::Range;
use ring::Queue;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ControlError {
    Access,
    Geometry,
    Cursors,
    Unsupported,
}

fn read(port: &mut impl ManagementPort, address: u32) -> Result<u32, ControlError> {
    port.read(address).map_err(|_| ControlError::Access)
}

// PF configuration and queue addresses remain frozen while enabled.
// This board can dereference only the low 4 GiB.
fn read_address(
    port: &mut impl ManagementPort,
    address: u32,
    invalid: ControlError,
) -> Result<u32, ControlError> {
    if read(port, address + size_of::<u32>() as u32)? != 0 {
        return Err(invalid);
    }
    read(port, address)
}

fn write(port: &mut impl ManagementPort, address: u32, data: u32) -> Result<(), ControlError> {
    port.write(address, data).map_err(|_| ControlError::Access)
}

/// Owns allocation for a fresh set of closed, unbound channels.
struct Channels {
    registers: Registers,
    count: u32,
    allocated: u32,
}
impl Channels {
    fn acquire(
        &mut self,
        port: &mut impl ManagementPort,
        request: ControlRequest,
    ) -> Result<ControlResponse, ControlError> {
        let mut response = ControlResponse {
            id: request.id,
            channel: request.channel,
            context: request.context,
            status: Status::SUCCESS,
        };
        if request.function != 0 {
            response.status = Status::INVALID_FUNCTION;
        } else if self.allocated == self.count {
            response.status = Status::NO_RESOURCES;
        } else {
            let base = self
                .registers
                .window_control(self.allocated)
                .ok_or(ControlError::Geometry)?;
            write(port, base + WindowControl::OWNER_OFFSET, request.function)?;
            write(
                port,
                base + WindowControl::OPEN_OFFSET,
                Switch::default().with_enabled(true).0,
            )?;
            response.channel = self.allocated;
            self.allocated += 1;
        }
        Ok(response)
    }
}

/// A session lives until cold reset. Discard it after any transport failure.
pub struct Control {
    config: u32,
    notify: u32,
    aperture: Range<u32>,
    channels: Channels,
    queue: Option<Queue>,
}

impl Control {
    /// Supply the trusted PF memory aperture, independent of peripheral MMIO.
    pub fn new(
        registers: Registers,
        base: u32,
        aperture: Range<u32>,
        count: u32,
    ) -> Result<Self, ControlError> {
        if !(1..=8).contains(&count)
            || registers.window_control(count - 1).is_none()
            || !base.is_multiple_of(4)
            || base.checked_add(ControlRegisters::SIZE - 1).is_none()
            || aperture.is_empty()
        {
            return Err(ControlError::Geometry);
        }
        let notify = base
            + ControlRegisters::NOTIFICATION_OFFSET
            + ControlNotificationRegisters::RESPONSE_OFFSET;
        Ok(Self {
            config: base + ControlRegisters::CONFIG_OFFSET,
            notify,
            aperture,
            channels: Channels {
                registers,
                count,
                allocated: 0,
            },
            queue: None,
        })
    }

    fn attach(&self, port: &mut impl ManagementPort) -> Result<Option<Queue>, ControlError> {
        let enabled = read(port, self.config + ControlConfiguration::ENABLE_OFFSET)?;
        if !Switch(enabled).enabled() {
            return Ok(None);
        }
        let attrs = self.config + ControlConfiguration::ATTRIBUTES_OFFSET;
        let mode = read(
            port,
            attrs + ContextAttributeRegisters::ADDRESS_SPACE_OFFSET,
        )?;
        if ContextAttributesAddressSpace(mode) != ContextAttributesAddressSpace::DEFAULT
            || read(port, attrs + ContextAttributeRegisters::PASID_OFFSET)? != 0
        {
            return Err(ControlError::Unsupported);
        }
        let bootstrap = self.config + ControlConfiguration::BOOTSTRAP_OFFSET;
        let descriptor = read_address(port, bootstrap, ControlError::Unsupported)?;
        Queue::attach(port, descriptor, &self.aperture).map(Some)
    }

    /// Called by the main task after the ISR signals possible work or free space.
    pub fn service(&mut self, port: &mut impl ManagementPort) -> Result<(), ControlError> {
        if self.queue.is_none() {
            self.queue = self.attach(port)?;
        }
        let Some(queue) = &self.queue else {
            return Ok(());
        };
        while let Some(out) = queue.response.reserve(port)? {
            let Some(input) = queue.command.peek(port)? else {
                break;
            };
            let request = ControlRequest::from_words(input.read_words(port)?);
            if request.opcode != ControlRequestOpcode::ACQUIRE_CHANNEL {
                return Err(ControlError::Unsupported);
            }
            input.publish(port, self.notify)?;
            let response = self.channels.acquire(port, request)?;
            out.write_words(port, response.into_words())?;
            out.publish(port, self.notify)?;
        }
        Ok(())
    }
}
