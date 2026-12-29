//! The PF owns geometry and the peer cursor. Keep geometry until cold reset.
use super::{ControlError as Error, read, read_address, write};
use crate::{
    ManagementPort,
    layout::{ControlQueue, ControlRequest, ControlResponse, ControlRingState as State},
};
use core::ops::Range;

pub(super) struct Ring {
    storage: Range<u32>,
    state: u32,
    mask: u32,
    stride: u32,
}

fn range(base: u32, size: u32, align: u32, aperture: &Range<u32>) -> Result<Range<u32>, Error> {
    let end = base.checked_add(size).ok_or(Error::Geometry)?;
    if !base.is_multiple_of(align) || base < aperture.start || end > aperture.end {
        return Err(Error::Geometry);
    }
    Ok(base..end)
}

impl Ring {
    pub(super) fn load(
        port: &mut impl ManagementPort,
        state: u32,
        stride: u32,
        align: u32,
        aperture: &Range<u32>,
    ) -> Result<Self, Error> {
        let base = read_address(port, state + State::BASE_OFFSET, Error::Geometry)?;
        let capacity = read(port, state + State::CAPACITY_OFFSET)?;
        if !capacity.is_power_of_two() {
            return Err(Error::Geometry);
        }
        let size = capacity.checked_mul(stride).ok_or(Error::Geometry)?;
        let storage = range(base, size, align, aperture)?;
        Ok(Self {
            storage,
            state,
            mask: capacity - 1,
            stride,
        })
    }
    pub(super) fn pointers(&self, port: &mut impl ManagementPort) -> Result<(u32, u32), Error> {
        let producer = read(port, self.state + State::PRODUCER_OFFSET)?;
        let consumer = read(port, self.state + State::CONSUMER_OFFSET)?;
        if producer.wrapping_sub(consumer) > self.mask + 1 {
            return Err(Error::Cursors);
        }
        Ok((producer, consumer))
    }
    fn entry(&self, index: u32) -> u32 {
        self.storage.start + (index & self.mask) * self.stride
    }
    pub(super) fn peek(&self, port: &mut impl ManagementPort) -> Result<Option<Slot>, Error> {
        let (producer, consumer) = self.pointers(port)?;
        Ok((producer != consumer).then(|| Slot {
            address: self.entry(consumer),
            cursor: self.state + State::CONSUMER_OFFSET,
            next: consumer.wrapping_add(1),
        }))
    }
    pub(super) fn reserve(&self, port: &mut impl ManagementPort) -> Result<Option<Slot>, Error> {
        let (producer, consumer) = self.pointers(port)?;
        Ok(
            (producer.wrapping_sub(consumer) <= self.mask).then(|| Slot {
                address: self.entry(producer),
                cursor: self.state + State::PRODUCER_OFFSET,
                next: producer.wrapping_add(1),
            }),
        )
    }
}

pub(super) struct Slot {
    address: u32,
    cursor: u32,
    next: u32,
}
impl Slot {
    // The ring validated the complete entry range before exposing this slot.
    pub(super) fn read_words<const N: usize>(
        &self,
        port: &mut impl ManagementPort,
    ) -> Result<[u32; N], Error> {
        let mut words = [0; N];
        for (word, address) in words.iter_mut().zip((self.address..).step_by(4)) {
            *word = read(port, address)?;
        }
        Ok(words)
    }

    pub(super) fn write_words<const N: usize>(
        &self,
        port: &mut impl ManagementPort,
        words: [u32; N],
    ) -> Result<(), Error> {
        for (word, address) in words.into_iter().zip((self.address..).step_by(4)) {
            write(port, address, word)?;
        }
        Ok(())
    }

    pub(super) fn publish(self, port: &mut impl ManagementPort) -> Result<(), Error> {
        write(port, self.cursor, self.next)
    }
}

pub(super) struct Queue {
    pub(super) command: Ring,
    pub(super) response: Ring,
    pub(super) descriptor: Range<u32>,
    pub(super) event: Option<Ring>,
}
impl Queue {
    pub(super) fn attach(
        port: &mut impl ManagementPort,
        base: u32,
        aperture: &Range<u32>,
    ) -> Result<Self, Error> {
        let descriptor = range(base, ControlQueue::SIZE, ControlQueue::ALIGN, aperture)?;
        let command = Ring::load(
            port,
            base + ControlQueue::COMMAND_OFFSET,
            ControlRequest::SIZE,
            ControlRequest::ALIGN,
            aperture,
        )?;
        let response = Ring::load(
            port,
            base + ControlQueue::RESPONSE_OFFSET,
            ControlResponse::SIZE,
            ControlResponse::ALIGN,
            aperture,
        )?;
        let queue = Self {
            descriptor,
            command,
            response,
            event: None,
        };
        if overlaps(&queue.descriptor, &queue.command.storage)
            || overlaps(&queue.descriptor, &queue.response.storage)
            || overlaps(&queue.command.storage, &queue.response.storage)
        {
            return Err(Error::Geometry);
        }
        Ok(queue)
    }
    pub(super) fn overlaps(&self, ring: &Ring) -> bool {
        [
            &self.descriptor,
            &self.command.storage,
            &self.response.storage,
        ]
        .into_iter()
        .any(|span| overlaps(span, &ring.storage))
    }
}

fn overlaps(a: &Range<u32>, b: &Range<u32>) -> bool {
    a.start < b.end && b.start < a.end
}
