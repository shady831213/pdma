//! A byte-addressable slice of the simulation file. Physical addressing
//! and the assignment of regions to clients belong to the platform.
use std::{fs::File, io, sync::atomic::Ordering};
use vm_memory::{Bytes, FileOffset, GuestAddress, GuestMemoryMmap};

fn outside() -> io::Error {
    io::Error::other("outside cosimulation memory region")
}

pub struct Memory {
    bytes: GuestMemoryMmap,
    size: u64,
}

impl Memory {
    pub(super) fn map(file: &File, offset: u64, size: u64) -> io::Result<Self> {
        let bytes = GuestMemoryMmap::from_ranges_with_files([(
            GuestAddress(0),
            usize::try_from(size).map_err(|_| outside())?,
            Some(FileOffset::new(file.try_clone()?, offset)),
        )])
        .map_err(io::Error::other)?;
        Ok(Self { bytes, size })
    }

    fn check(&self, offset: u64, len: usize) -> io::Result<()> {
        if offset > self.size || len as u64 > self.size - offset {
            return Err(outside());
        }
        Ok(())
    }
    // A naturally aligned 32-bit publication (mailbox index or control
    // cursor) must never tear. Partial writes touch only their own bytes.
    pub fn read(&self, offset: u64, mut data: &mut [u8]) -> io::Result<()> {
        self.check(offset, data.len())?;
        let mut addr = offset;
        while !data.is_empty() {
            let n = if addr.is_multiple_of(4) && data.len() >= 4 {
                let word: u32 = self
                    .bytes
                    .load(GuestAddress(addr), Ordering::Acquire)
                    .map_err(io::Error::other)?;
                data[..4].copy_from_slice(&word.to_le_bytes());
                4
            } else {
                data[0] = self
                    .bytes
                    .load(GuestAddress(addr), Ordering::Acquire)
                    .map_err(io::Error::other)?;
                1
            };
            data = &mut data[n..];
            addr += n as u64;
        }
        Ok(())
    }
    pub fn write(&self, offset: u64, mut data: &[u8]) -> io::Result<()> {
        self.check(offset, data.len())?;
        let mut addr = offset;
        while !data.is_empty() {
            let n = if addr.is_multiple_of(4) && data.len() >= 4 {
                let word = u32::from_le_bytes(data[..4].try_into().unwrap());
                self.bytes
                    .store(word, GuestAddress(addr), Ordering::Release)
                    .map_err(io::Error::other)?;
                4
            } else {
                self.bytes
                    .store(data[0], GuestAddress(addr), Ordering::Release)
                    .map_err(io::Error::other)?;
                1
            };
            data = &data[n..];
            addr += n as u64;
        }
        Ok(())
    }
}
