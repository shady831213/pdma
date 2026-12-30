//! Single-hart reference firmware for the managed subsystem.
#![no_std]
#![no_main]
#![deny(unsafe_op_in_unsafe_fn)]

mod board;
mod interrupt;
#[cfg(feature = "mailbox-test")]
mod mailbox;

use pdma_firmware::{Control, boot};

// SAFETY: the only application entry called by vfw after board and heap setup.
#[unsafe(no_mangle)]
pub extern "C" fn main() -> u32 {
    interrupt::init();
    let mut port = board::Port::default();
    let Ok(count) = boot(&mut port, board::REGISTERS) else {
        return 1;
    };
    port.channels = count;
    let Ok(mut control) = Control::new(
        board::REGISTERS,
        board::CONTROL,
        board::HOST,
        count,
        board::FUNCTIONS,
    ) else {
        return 1;
    };
    // A sticky DMA fault may precede control enable or the first ISR.
    if control.service(&mut port).is_err() {
        return 1;
    }
    #[cfg(feature = "mailbox-test")]
    let mut first = true;
    loop {
        let wake = interrupt::wait();
        if control.service(&mut port).is_err() {
            return 1;
        }
        wake.complete();
        #[cfg(feature = "mailbox-test")]
        if first {
            first = false;
            if !mailbox::exercise() {
                return 11;
            }
        }
    }
}
