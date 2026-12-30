//! A single trusted PF manages channels on behalf of their Work owners.
//! Every wake drains published requests until the response ring fills.
mod channels;
mod contexts;
mod events;
mod fatal;
mod ring;
use crate::MAX_CHANNELS;
use crate::{
    ManagementPort, Registers,
    layout::{
        ContextAttributeRegisters, ContextAttributesAddressSpace, ControlConfiguration,
        ControlNotificationRegisters, ControlRegisters, ControlRequest, ControlRequestOpcode as Op,
        ControlResponse, ControlResponseStatus as Status, Doorbell, Switch,
    },
};
use core::ops::Range;
use fatal::Health;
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

/// A session lives until cold reset. Discard it after any transport failure.
pub struct Control {
    config: u32,
    notify: u32,
    aperture: Range<u32>,
    registers: Registers,
    count: u32,
    functions: u32,
    owners: [Option<u32>; MAX_CHANNELS as usize],
    health: Health,
    queue: Option<Queue>,
}

impl Control {
    /// The control aperture belongs to the PF. Channel targets are in `0..functions`.
    pub fn new(
        registers: Registers,
        base: u32,
        aperture: Range<u32>,
        count: u32,
        functions: u32,
    ) -> Result<Self, ControlError> {
        if !base.is_multiple_of(4)
            || base.checked_add(ControlRegisters::SIZE - 1).is_none()
            || functions == 0
            || aperture.is_empty()
            || !(1..=MAX_CHANNELS).contains(&count)
            || !registers.dma.is_multiple_of(4)
            || !registers.contexts.is_multiple_of(4)
            || registers
                .contexts
                .checked_add(crate::layout::ContextManagementRegisters::SIZE - 1)
                .is_none()
            || registers.channel_reset(count - 1).is_none()
            || registers.window_control(count - 1).is_none()
        {
            return Err(ControlError::Geometry);
        }
        Ok(Self {
            config: base + ControlRegisters::CONFIG_OFFSET,
            notify: base + ControlRegisters::NOTIFICATION_OFFSET,
            registers,
            count,
            functions,
            owners: [None; MAX_CHANNELS as usize],
            health: Health::Healthy,
            aperture,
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
        let mut queue = Queue::attach(port, descriptor, &self.aperture)?;
        queue.attach_events(port, &self.aperture, self.notify)?;
        Ok(Some(queue))
    }

    /// Run at startup and on every wake, even if the PF cannot consume a response.
    pub fn service(&mut self, port: &mut impl ManagementPort) -> Result<(), ControlError> {
        if self.queue.is_none() {
            self.observe(port)?;
            self.queue = self.attach(port)?;
        }
        let bell = self.notify + ControlNotificationRegisters::RESPONSE_OFFSET;
        loop {
            self.observe(port)?;
            let Some(queue) = &self.queue else {
                break;
            };
            let Some(out) = queue.response.reserve(port)? else {
                break;
            };
            let Some(input) = queue.command.peek(port)? else {
                break;
            };
            let request = ControlRequest::from_words(input.read_words(port)?);
            if !matches!(
                request.opcode,
                Op::ACQUIRE_CHANNEL
                    | Op::RELEASE_CHANNEL
                    | Op::RESET_CHANNEL
                    | Op::CREATE_CONTEXT
                    | Op::DRAIN_CONTEXT
                    | Op::ABORT_CONTEXT
                    | Op::DESTROY_CONTEXT
                    | Op::RESET_DMA
                    | Op::RESET_EVENTS
            ) {
                return Err(ControlError::Unsupported);
            }
            input.publish(port)?;
            write(port, bell, Doorbell::default().with_pulse(true).0)?;
            let response = self.execute(port, request)?;
            out.write_words(port, response.into_words())?;
            out.publish(port)?;
            write(port, bell, Doorbell::default().with_pulse(true).0)?;
        }
        Ok(())
    }

    fn execute(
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
        self.observe(port)?;
        response.status = match request.opcode {
            Op::RESET_EVENTS => self
                .queue
                .as_mut()
                .ok_or(ControlError::Geometry)?
                .reset_events(port, &self.aperture, self.notify)?,
            Op::RESET_DMA => self.reset_dma(port)?,
            _ if self.failed() => Status::DEVICE_FAILED,
            _ if request.function >= self.functions => Status::INVALID_FUNCTION,
            Op::CREATE_CONTEXT | Op::DRAIN_CONTEXT | Op::ABORT_CONTEXT | Op::DESTROY_CONTEXT => {
                self.manage_context(port, request, &mut response)?
            }
            Op::ACQUIRE_CHANNEL => self.acquire(port, request.function, &mut response.channel)?,
            Op::RESET_CHANNEL | Op::RELEASE_CHANNEL => self.reset_channel(
                port,
                request.function,
                request.channel,
                request.opcode == Op::RELEASE_CHANNEL,
            )?,
            _ => return Err(ControlError::Unsupported),
        };
        Ok(response)
    }
}
