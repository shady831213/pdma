//! Terminus supplies region-relative byte offsets. The control mapping
//! admits only the aligned RV32 word operations supported by this board.
use pdma_cosim_link::{memory::Memory, platform::Platform};
use std::rc::Rc;
use terminus::memory::prelude::*;

#[derive_io(Bytes)]
pub struct Mapped(pub Area);
pub enum Area {
    Ram(Rc<Platform>),
    Control(Rc<Platform>),
}

impl Mapped {
    fn view(&self, addr: u64, len: usize) -> Result<&Memory, String> {
        match &self.0 {
            Area::Ram(memory) => Ok(memory.ram()),
            Area::Control(memory) if addr.is_multiple_of(4) && len == 4 => {
                memory.host().map_err(|e| e.to_string())
            }
            Area::Control(_) => Err("expected an aligned PF control word".into()),
        }
    }
}
impl BytesAccess for Mapped {
    fn write(&self, addr: &u64, data: &[u8]) -> Result<usize, String> {
        self.view(*addr, data.len())?
            .write(*addr, data)
            .map_err(|e| e.to_string())?;
        Ok(data.len())
    }
    fn read(&self, addr: &u64, data: &mut [u8]) -> Result<usize, String> {
        self.view(*addr, data.len())?
            .read(*addr, data)
            .map_err(|e| e.to_string())?;
        Ok(data.len())
    }
}
