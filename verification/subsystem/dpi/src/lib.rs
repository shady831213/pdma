//! One simulator per process. Only the two workers touch the socket.
//! A full queue is an infrastructure failure. Never drop a pulse silently.
#![deny(unsafe_code)]

use pdma_cosim_link::{Irq, Message};
use std::sync::{
    OnceLock,
    atomic::{AtomicU32, Ordering},
};
#[cfg(not(test))]
mod mailbox;
mod memory;
mod transport;
use transport::Bridge;

static LINK: OnceLock<Bridge> = OnceLock::new();
// Only the SV bus driver dequeues. It reads this latch before polling again.
static DATA: AtomicU32 = AtomicU32::new(0);

// SAFETY: unique simulator export, no pointers. SV calls once per run.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_link_start() -> i32 {
    i32::from(LINK.set(Bridge::start()).is_ok())
}

// SAFETY: unique integer-only DPI export returning {kind,byte_address}.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_link_poll() -> u64 {
    let Some(link) = LINK.get() else {
        return u64::MAX;
    };
    match link.poll() {
        Ok(None) => 0,
        Ok(Some(Message::Read(address))) => (1_u64 << 32) | u64::from(address),
        Ok(Some(Message::Write(address, data))) => {
            DATA.store(data, Ordering::Relaxed);
            (2_u64 << 32) | u64::from(address)
        }
        Ok(Some(Message::Sleeping)) => 3_u64 << 32,
        Ok(Some(Message::Stopped)) => 4_u64 << 32,
        Ok(Some(Message::Delivered(irq))) => (5_u64 << 32) | irq as u64,
        _ => u64::MAX,
    }
}

// SAFETY: unique DPI export returning an unsigned 32-bit SV int.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_link_data() -> u32 {
    DATA.load(Ordering::Relaxed)
}

// SAFETY: unique DPI export. Both arguments are passed by value.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_link_post(kind: u32, value: u32) -> i32 {
    let message = match kind {
        1 => Message::Reply(value),
        2 => {
            let Some(irq) = Irq::from_pin(value) else {
                return 0;
            };
            Message::Interrupt(irq)
        }
        3 => Message::Stop,
        _ => return 0,
    };
    i32::from(LINK.get().is_some_and(|link| link.post(message)))
}
