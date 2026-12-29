//! The board routes the PF request pulse to the first external source.
use core::sync::atomic::{AtomicBool, Ordering};
use vfw_core::arch::{
    self,
    rv::{
        plic::Plic,
        riscv::{
            asm,
            interrupt::machine,
            register::{mcause::Interrupt, mie},
        },
    },
};

const PLIC: Plic = Plic::new(0x0c00_0000, 7);
const REQUEST: usize = 1;
#[cfg(feature = "mailbox-test")]
pub(super) static COUNT: core::sync::atomic::AtomicU32 = core::sync::atomic::AtomicU32::new(0);
static NOTIFIED: AtomicBool = AtomicBool::new(false);

extern "C" fn external() {
    let source = PLIC.claim(0);
    if source == REQUEST {
        #[cfg(feature = "mailbox-test")]
        COUNT.fetch_add(1, Ordering::Release);
        NOTIFIED.store(true, Ordering::Release);
    }
    if source != 0 {
        PLIC.complete(source, 0);
    }
}

pub(super) fn init() {
    machine::disable();
    // SAFETY: the sole hart installs its static handler with MIE clear.
    unsafe {
        arch::register_int_handler(Interrupt::MachineExternal, external);
    }
    PLIC.set_pri(REQUEST, 1);
    PLIC.set_threshold(0, 0);
    PLIC.enable(REQUEST, 0);
    // SAFETY: mtvec, the stack and the external interrupt handler are ready.
    // No critical section spans this boot-time transition.
    unsafe {
        mie::set_mext();
        machine::enable();
    }
}

pub(super) fn wait() {
    while !NOTIFIED.swap(false, Ordering::Acquire) {
        // Mask global dispatch across the last check and WFI. MEIE stays set,
        // so a pending request wakes the hart and traps when MIE is restored.
        machine::free(|| {
            if !NOTIFIED.load(Ordering::Acquire) {
                asm::wfi();
            }
        });
    }
}
