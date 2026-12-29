//! Fixed-width messages on a private local stream. One external memory
//! operation per hart may be outstanding. Interrupts never consume its reply.
#![forbid(unsafe_code)]
pub mod memory;
pub mod platform;

use std::io::{self, Read, Write};

pub const SOCKET: &str = "hart.sock";

/// The two external interrupt sources on the reference board.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(u32)]
pub enum Irq {
    Request = 1,
    DmaFatal = 2,
}

impl Irq {
    pub fn from_pin(pin: u32) -> Option<Self> {
        match pin {
            1 => Some(Self::Request),
            2 => Some(Self::DmaFatal),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Message {
    Read(u32),
    Write(u32, u32),
    Sleeping,
    Reply(u32),
    Interrupt(Irq),
    Stop,
    Stopped,
    Delivered(Irq),
}

impl Message {
    pub fn send(self, mut stream: impl Write) -> io::Result<()> {
        let (kind, address, data) = match self {
            Self::Read(a) => (1, a, 0),
            Self::Write(a, v) => (2, a, v),
            Self::Sleeping => (3, 0, 0),
            Self::Reply(v) => (4, 0, v),
            Self::Interrupt(irq) => (5, irq as u32, 0),
            Self::Stop => (6, 0, 0),
            Self::Stopped => (7, 0, 0),
            Self::Delivered(irq) => (8, irq as u32, 0),
        };
        let mut bytes = [kind; 9];
        bytes[1..5].copy_from_slice(&address.to_le_bytes());
        bytes[5..].copy_from_slice(&data.to_le_bytes());
        stream.write_all(&bytes)
    }

    pub fn receive(mut stream: impl Read) -> io::Result<Self> {
        let mut bytes = [0; 9];
        stream.read_exact(&mut bytes)?;
        let a = u32::from_le_bytes(bytes[1..5].try_into().unwrap());
        let v = u32::from_le_bytes(bytes[5..].try_into().unwrap());
        match (bytes[0], a, v) {
            (1, a, 0) => Ok(Self::Read(a)),
            (2, a, v) => Ok(Self::Write(a, v)),
            (3, 0, 0) => Ok(Self::Sleeping),
            (4, 0, v) => Ok(Self::Reply(v)),
            (5, id, 0) => Ok(Self::Interrupt(Irq::from_pin(id).ok_or_else(|| {
                io::Error::new(io::ErrorKind::InvalidData, "unknown IRQ")
            })?)),
            (6, 0, 0) => Ok(Self::Stop),
            (7, 0, 0) => Ok(Self::Stopped),
            (8, id, 0) => Ok(Self::Delivered(Irq::from_pin(id).ok_or_else(|| {
                io::Error::new(io::ErrorKind::InvalidData, "unknown IRQ")
            })?)),
            _ => Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "invalid cosimulation message",
            )),
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn io_and_notification_frames_stay_separate() {
        let mut bytes = Vec::new();
        let operations = [
            Message::Write(0xfeed_0010, 0x1234),
            Message::Interrupt(Irq::Request),
            Message::Interrupt(Irq::DmaFatal),
            Message::Delivered(Irq::Request),
            Message::Delivered(Irq::DmaFatal),
            Message::Reply(0),
            Message::Sleeping,
            Message::Stop,
            Message::Stopped,
        ];
        for op in operations {
            op.send(&mut bytes).unwrap();
        }
        let mut input = bytes.as_slice();
        for expected in operations {
            assert_eq!(Message::receive(&mut input).unwrap(), expected);
        }
        assert!(Message::receive(input).is_err());
    }
    #[test]
    fn concurrent_sources_remain_distinct_and_unknown_lines_fail() {
        let request = Message::receive(&[5, 1, 0, 0, 0, 0, 0, 0, 0][..]).unwrap();
        let fatal = Message::receive(&[5, 2, 0, 0, 0, 0, 0, 0, 0][..]).unwrap();
        assert_ne!(request, fatal);
        assert!(Message::receive(&[5, 3, 0, 0, 0, 0, 0, 0, 0][..]).is_err());
    }
    #[test]
    fn incomplete_and_unknown_frames_fail() {
        assert!(Message::receive(&[1; 8][..]).is_err());
        assert!(Message::receive(&[10; 9][..]).is_err());
    }
}
