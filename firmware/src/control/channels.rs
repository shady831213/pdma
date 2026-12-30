//! A closed window can still have an owner. Commit grant changes only after
//! observing DMA health at the hardware transition.
use super::{Control, ControlError, read, write};
use crate::{
    ManagementPort,
    layout::{ControlResponseStatus as Status, Reset, Switch, WindowControl},
};

impl Control {
    fn window(&self, index: u32) -> Result<u32, ControlError> {
        self.registers
            .window_control(index)
            .ok_or(ControlError::Geometry)
    }
    pub(super) fn set_open(
        &self,
        port: &mut impl ManagementPort,
        index: u32,
        open: bool,
    ) -> Result<(), ControlError> {
        write(
            port,
            self.window(index)? + WindowControl::OPEN_OFFSET,
            Switch::default().with_enabled(open).0,
        )
    }

    pub(super) fn acquire(
        &mut self,
        port: &mut impl ManagementPort,
        function: u32,
        channel: &mut u32,
    ) -> Result<Status, ControlError> {
        let Some(slot) = self
            .owners
            .iter()
            .take(self.count as usize)
            .position(Option::is_none)
        else {
            return Ok(Status::NO_RESOURCES);
        };
        let index = slot as u32;
        write(
            port,
            self.window(index)? + WindowControl::OWNER_OFFSET,
            function,
        )?;
        self.observe(port)?;
        if self.failed() {
            return Ok(Status::DEVICE_FAILED);
        }
        self.set_open(port, index, true)?;
        self.observe(port)?;
        if self.failed() {
            return Ok(Status::DEVICE_FAILED);
        }
        self.owners[slot] = Some(function);
        *channel = index;
        Ok(Status::SUCCESS)
    }

    pub(super) fn reset_channel(
        &mut self,
        port: &mut impl ManagementPort,
        function: u32,
        index: u32,
        release: bool,
    ) -> Result<Status, ControlError> {
        if index >= self.count {
            return Ok(Status::INVALID_CHANNEL);
        }
        match self.owners[index as usize] {
            None => return Ok(Status::NOT_ALLOCATED),
            Some(owner) if owner != function => return Ok(Status::PERMISSION_DENIED),
            Some(_) => {}
        }
        let reset = self
            .registers
            .channel_reset(index)
            .ok_or(ControlError::Geometry)?;
        self.set_open(port, index, false)?;
        write(port, reset, Reset::default().with_request(true).0)?;
        // A fatal wake can close peers immediately. It cannot cancel the
        // already issued reset or authorize early release of its memory.
        while Reset(read(port, reset)?).request() {
            self.observe(port)?;
        }
        self.observe(port)?;
        if self.failed() {
            return Ok(Status::DEVICE_FAILED);
        }
        if release {
            self.owners[index as usize] = None;
        } else {
            self.set_open(port, index, true)?;
            self.observe(port)?;
            if self.failed() {
                return Ok(Status::DEVICE_FAILED);
            }
        }
        Ok(Status::SUCCESS)
    }
}
