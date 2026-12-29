//! Address map shared by the supervisor, reference hart and simulator.
//! Only this layer knows the board's regions and the PF enable gate.
use crate::memory::Memory;
use serde::Deserialize;
use std::{
    env,
    fs::{File, OpenOptions},
    io,
    path::Path,
};

pub const FILE_ENV: &str = "PDMA_COSIM_MEMORY";
pub const BOARD_ENV: &str = "PDMA_COSIM_BOARD";
pub const PLIC: std::ops::Range<u64> = 0x0c00_0000..0x0c40_0000;
pub const MMIO: std::ops::Range<u64> = 0x1000_0000..0x1100_3000;
const PAGE: u64 = 4096;

#[derive(Clone, Copy, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Region {
    pub base: u64,
    pub size: u64,
}

impl Region {
    pub fn offset(self, address: u64) -> io::Result<u64> {
        address
            .checked_sub(self.base)
            .filter(|n| *n < self.size)
            .ok_or_else(|| io::Error::other("outside board region"))
    }

    fn range(self) -> io::Result<std::ops::Range<u64>> {
        if self.size == 0
            || !self.base.is_multiple_of(PAGE)
            || !self.size.is_multiple_of(PAGE)
            || self
                .base
                .checked_add(self.size)
                .is_none_or(|end| end > u32::MAX.into())
        {
            return Err(io::Error::other(
                "expected a page-aligned RV32 memory region",
            ));
        }
        Ok(self.base..self.base + self.size)
    }
}

#[derive(Clone, Copy, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Layout {
    pub hart: Region,
    pub pf: Region,
}

impl Layout {
    pub fn parse(board: &str) -> io::Result<Self> {
        let layout: Self = toml::from_str(board).map_err(io::Error::other)?;
        let ranges = [layout.hart.range()?, layout.pf.range()?, PLIC, MMIO];
        for (index, region) in ranges.iter().enumerate() {
            if ranges[..index]
                .iter()
                .any(|other| region.start < other.end && other.start < region.end)
            {
                return Err(io::Error::other("board memory overlaps RAM or MMIO"));
            }
        }
        Ok(layout)
    }
    fn file_size(self) -> u64 {
        // A private page for the enable bit, outside both guest apertures.
        PAGE + self.hart.size + self.pf.size
    }
    pub fn initialize(self, file: &File) -> io::Result<()> {
        file.set_len(self.file_size())
    }
}

pub struct Platform {
    pub layout: Layout,
    gate: Memory,
    ram: Memory,
    pf: Memory,
}
impl Platform {
    pub fn open(path: impl AsRef<Path>, layout: Layout) -> io::Result<Self> {
        let file = OpenOptions::new().read(true).write(true).open(path)?;
        if file.metadata()?.len() != layout.file_size() {
            return Err(io::Error::other("wrong shared memory size"));
        }
        Ok(Self {
            layout,
            gate: Memory::map(&file, 0, PAGE)?,
            ram: Memory::map(&file, PAGE, layout.hart.size)?,
            pf: Memory::map(&file, PAGE + layout.hart.size, layout.pf.size)?,
        })
    }
    pub fn from_env() -> io::Result<Self> {
        let board = env::var(BOARD_ENV).map_err(io::Error::other)?;
        Self::open(
            env::var_os(FILE_ENV).ok_or_else(|| io::Error::other("missing shared memory"))?,
            Layout::parse(&board)?,
        )
    }
    pub fn ram(&self) -> &Memory {
        &self.ram
    }
    /// PF software and the DMA target have access before CPU publication.
    pub fn pf(&self) -> &Memory {
        &self.pf
    }
    pub fn set_host_enabled(&self, enabled: bool) {
        self.gate
            .write(0, &[u8::from(enabled)])
            .expect("mapping flag");
    }
    /// Checked on each hart transfer. No cached grant across reset.
    pub fn host(&self) -> io::Result<&Memory> {
        let mut gate = [0];
        self.gate.read(0, &mut gate)?;
        if gate[0] != 1 {
            return Err(io::Error::other("PF aperture closed"));
        }
        Ok(self.pf())
    }
}
