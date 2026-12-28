//! Single-hart reference firmware for the managed subsystem.
#![no_std]
#![no_main]
#![deny(unsafe_op_in_unsafe_fn)]

mod board;
mod interrupt;

use pdma_firmware::{Control, boot};

// SAFETY: the only application entry called by vfw after board and heap setup.
#[unsafe(no_mangle)]
pub extern "C" fn main() -> u32 {
    interrupt::init();
    let mut port = board::Port;
    let Ok(count) = boot(&mut port, board::REGISTERS) else {
        return 1;
    };
    let Ok(mut control) = Control::new(board::REGISTERS, board::CONTROL, board::HOST, count) else {
        return 1;
    };
    loop {
        interrupt::wait();
        if control.service(&mut port).is_err() {
            return 1;
        }
    }
}
