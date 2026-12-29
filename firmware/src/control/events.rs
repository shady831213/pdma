//! PF events are lossy on failure. Only explicit reattachment may restart
//! publication. The original queue descriptor and both RPC rings stay live.
use super::{
    ControlError,
    ring::{Queue, Ring},
    write,
};
use crate::{
    ManagementPort,
    layout::{
        ControlEvent, ControlEventKind, ControlNotificationRegisters as Notify, ControlQueue,
        ControlResponseStatus as Status, Doorbell, EventRingError, EventRingErrorCode as Code,
    },
};
use core::ops::Range;

fn classify(error: ControlError) -> Code {
    match error {
        ControlError::Access => Code::ACCESS_ERROR,
        _ => Code::INVALID_RING,
    }
}

impl Queue {
    fn event_ring(
        &self,
        port: &mut impl ManagementPort,
        aperture: &Range<u32>,
    ) -> Result<Ring, ControlError> {
        let ring = Ring::load(
            port,
            self.descriptor.start + ControlQueue::EVENT_OFFSET,
            ControlEvent::SIZE,
            ControlEvent::ALIGN,
            aperture,
        )?;
        if self.overlaps(&ring) || ring.pointers(port)? != (0, 0) {
            return Err(ControlError::Geometry);
        }
        Ok(ring)
    }

    pub(super) fn attach_events(
        &mut self,
        port: &mut impl ManagementPort,
        aperture: &Range<u32>,
        notify: u32,
    ) -> Result<(), ControlError> {
        match self.event_ring(port, aperture) {
            Ok(ring) => self.event = Some(ring),
            Err(error) => self.stop_events(port, notify, classify(error))?,
        }
        Ok(())
    }

    pub(super) fn reset_events(
        &mut self,
        port: &mut impl ManagementPort,
        aperture: &Range<u32>,
        notify: u32,
    ) -> Result<Status, ControlError> {
        if self.event.is_some() {
            return Ok(Status::INVALID_STATE);
        }
        let Ok(ring) = self.event_ring(port, aperture) else {
            return Ok(Status::INVALID_STATE);
        };
        write(
            port,
            notify + Notify::EVENT_ERROR_OFFSET,
            EventRingError::default().with_code(Code::NONE).0,
        )?;
        self.event = Some(ring);
        Ok(Status::SUCCESS)
    }

    pub(super) fn report_fatal(
        &mut self,
        port: &mut impl ManagementPort,
        notify: u32,
        code: u32,
    ) -> Result<(), ControlError> {
        let Some(ring) = &self.event else {
            return Ok(());
        };
        let event = ControlEvent {
            kind: ControlEventKind::DMA_FATAL,
            code,
        };
        let result = ring.reserve(port).map_err(classify).and_then(|slot| {
            let slot = slot.ok_or(Code::OVERFLOW)?;
            slot.write_words(port, event.into_words())
                .map_err(classify)?;
            slot.publish(port).map_err(classify)
        });
        match result {
            Ok(()) => signal(port, notify),
            Err(error) => self.stop_events(port, notify, error),
        }
    }

    fn stop_events(
        &mut self,
        port: &mut impl ManagementPort,
        notify: u32,
        error: Code,
    ) -> Result<(), ControlError> {
        self.event = None;
        write(
            port,
            notify + Notify::EVENT_ERROR_OFFSET,
            EventRingError::default().with_code(error).0,
        )?;
        signal(port, notify)
    }
}

fn signal(port: &mut impl ManagementPort, notify: u32) -> Result<(), ControlError> {
    write(
        port,
        notify + Notify::EVENT_OFFSET,
        Doorbell::default().with_pulse(true).0,
    )
}
