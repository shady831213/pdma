//! Device-wide fault containment is independent of the PF response ring.
use super::{Control, ControlError, read, write};
use crate::{
    ManagementPort,
    layout::{ControlResponseStatus as Status, DmaControl, DmaFatal, DmaFatalCode, Reset, Switch},
};

pub(super) enum Health {
    Healthy,
    Pending(u32),
    Reported,
}

impl Control {
    fn global(&self, offset: u32) -> Result<u32, ControlError> {
        self.registers
            .dma_control(offset)
            .ok_or(ControlError::Geometry)
    }
    pub(super) fn failed(&self) -> bool {
        !matches!(self.health, Health::Healthy)
    }

    fn close_windows(&self, port: &mut impl ManagementPort) -> Result<(), ControlError> {
        for index in 0..self.count {
            self.set_open(port, index, false)?;
        }
        Ok(())
    }

    pub(super) fn observe(&mut self, port: &mut impl ManagementPort) -> Result<(), ControlError> {
        if !self.failed() {
            let cause = DmaFatal(read(port, self.global(DmaControl::FATAL_OFFSET)?)?).code();
            if cause == DmaFatalCode::NONE {
                return Ok(());
            }
            self.close_windows(port)?;
            write(
                port,
                self.global(DmaControl::IRQ_ENABLE_OFFSET)?,
                Switch::default().with_enabled(false).0,
            )?;
            self.health = Health::Pending(cause.0);
        }
        if let (Health::Pending(code), Some(queue)) = (&self.health, &mut self.queue) {
            queue.report_fatal(port, self.notify, *code)?;
            self.health = Health::Reported;
        }
        Ok(())
    }

    pub(super) fn reset_dma(
        &mut self,
        port: &mut impl ManagementPort,
    ) -> Result<Status, ControlError> {
        self.close_windows(port)?;
        let reset = self.global(DmaControl::RESET_OFFSET)?;
        write(port, reset, Reset::default().with_request(true).0)?;
        while Reset(read(port, reset)?).request() {
            core::hint::spin_loop();
        }
        // Hardware reset drops IRQ enable. The grants and PF rings survive.
        write(
            port,
            self.global(DmaControl::IRQ_ENABLE_OFFSET)?,
            Switch::default().with_enabled(true).0,
        )?;
        self.health = Health::Healthy;
        self.observe(port)?;
        Ok(if self.failed() {
            Status::DEVICE_FAILED
        } else {
            Status::SUCCESS
        })
    }
}
