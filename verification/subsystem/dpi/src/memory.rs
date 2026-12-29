//! Both the VIP backing and the PF allocator access this same aperture.
//! All addresses crossing DPI are simulation addresses, never host pointers.
use pdma_cosim_link::{memory::Memory, platform::Platform};
use std::sync::OnceLock;
pub(super) fn shared() -> &'static Platform {
    static MEMORY: OnceLock<Platform> = OnceLock::new();
    MEMORY.get_or_init(|| Platform::from_env().expect("simulation mapping"))
}
fn resolve(addr: u64, width: u32, hart: u32) -> Option<(&'static Memory, u64)> {
    if !matches!(width, 1 | 4) || !addr.is_multiple_of(u64::from(width)) {
        return None;
    }
    let board = shared();
    let (memory, region) = match hart {
        0 => (board.pf(), board.layout.pf),
        1 => (board.ram(), board.layout.hart),
        _ => return None,
    };
    Some((memory, region.offset(addr).ok()?))
}
// SAFETY: unique integer-only simulator export. Only the RTL mapping monitor calls it.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_host_enable(enabled: u32) {
    shared().set_host_enabled(enabled == 1);
}
// SAFETY: unique integer-only simulator export. Bit 32 indicates a successful read.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_mem_read(addr: u64, width: u32, hart: u32) -> u64 {
    let Some((view, offset)) = resolve(addr, width, hart) else {
        return 0;
    };
    let mut value = [0u8; 4];
    if view.read(offset, &mut value[..width as usize]).is_err() {
        return 0;
    }
    (1u64 << 32) | u64::from(u32::from_le_bytes(value))
}
// SAFETY: unique integer-only simulator export. Only checked offsets reach the mapping.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_mem_write(addr: u64, width: u32, data: u32, hart: u32) -> i32 {
    let Some((view, offset)) = resolve(addr, width, hart) else {
        return 0;
    };
    i32::from(
        view.write(offset, &data.to_le_bytes()[..width as usize])
            .is_ok(),
    )
}
