//! PF 0 owns every allocated channel. Keep the grant until reset finishes.
use super::{ControlError, ManagementPort, Op, Registers, read, write};
use crate::{
    MAX_CHANNELS,
    layout::{
        ControlRequest, ControlResponse, ControlResponseStatus as Status, Reset, Switch,
        WindowControl,
    },
};

pub(super) struct Channels {
    registers: Registers,
    count: u32,
    allocated: u8,
}

impl Channels {
    pub(super) fn new(registers: Registers, count: u32) -> Result<Self, ControlError> {
        if !(1..=MAX_CHANNELS).contains(&count)
            || !registers.dma.is_multiple_of(4)
            || registers.channel_reset(count - 1).is_none()
            || registers.window_control(count - 1).is_none()
        {
            return Err(ControlError::Geometry);
        }
        Ok(Self {
            registers,
            count,
            allocated: 0,
        })
    }

    pub(super) fn execute(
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
        } else if request.opcode == Op::ACQUIRE_CHANNEL {
            let index = self.allocated.trailing_ones();
            if index >= self.count {
                response.status = Status::NO_RESOURCES;
            } else {
                let base = self
                    .registers
                    .window_control(index)
                    .ok_or(ControlError::Geometry)?;
                write(port, base + WindowControl::OWNER_OFFSET, request.function)?;
                set_open(port, base, true)?;
                self.allocated |= 1 << index;
                response.channel = index;
            }
        } else if request.channel >= self.count {
            response.status = Status::INVALID_CHANNEL;
        } else if self.allocated & (1 << request.channel) == 0 {
            response.status = Status::NOT_ALLOCATED;
        } else {
            self.reset(port, request.channel, request.opcode == Op::RELEASE_CHANNEL)?;
        }
        Ok(response)
    }

    fn reset(
        &mut self,
        port: &mut impl ManagementPort,
        index: u32,
        release: bool,
    ) -> Result<(), ControlError> {
        let window = self
            .registers
            .window_control(index)
            .ok_or(ControlError::Geometry)?;
        let reset = self
            .registers
            .channel_reset(index)
            .ok_or(ControlError::Geometry)?;
        // The PF has already synchronized Work writes. Closing blocks new
        // admissions. Only the DMA can report completion of the memory drain.
        set_open(port, window, false)?;
        write(port, reset, Reset::default().with_request(true).0)?;
        while Reset(read(port, reset)?).request() {
            core::hint::spin_loop();
        }
        if release {
            self.allocated &= !(1 << index);
            Ok(())
        } else {
            set_open(port, window, true)
        }
    }
}

fn set_open(port: &mut impl ManagementPort, base: u32, open: bool) -> Result<(), ControlError> {
    write(
        port,
        base + WindowControl::OPEN_OFFSET,
        Switch::default().with_enabled(open).0,
    )
}
