//! Request is a pulse. DMA fatal stays asserted until firmware masks it or resets DMA.
use core::sync::atomic::{AtomicU32, Ordering};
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
const DMA_FATAL: usize = 2;
#[cfg(feature = "mailbox-test")]
pub(super) static COUNT: core::sync::atomic::AtomicU32 = core::sync::atomic::AtomicU32::new(0);
static NOTIFIED: AtomicU32 = AtomicU32::new(0);

extern "C" fn external() {
    let source = PLIC.claim(0);
    if source == REQUEST {
        #[cfg(feature = "mailbox-test")]
        COUNT.fetch_add(1, Ordering::Release);
    }
    if source == REQUEST || source == DMA_FATAL {
        NOTIFIED.fetch_or(1 << source, Ordering::Release);
    }
    // Defer completion for a level source. Otherwise an asserted line
    // could keep re-entering the ISR and starve the task that clears it.
    if source == DMA_FATAL {
        return;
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
    PLIC.set_pri(DMA_FATAL, 2);
    PLIC.set_threshold(0, 0);
    PLIC.enable(REQUEST, 0);
    PLIC.enable(DMA_FATAL, 0);
    // SAFETY: mtvec, the stack and the external interrupt handler are ready.
    // No critical section spans this boot-time transition.
    unsafe {
        mie::set_mext();
        machine::enable();
    }
}

pub(super) struct Wake(u32);
impl Wake {
    pub(super) fn complete(self) {
        if self.0 & (1 << DMA_FATAL) != 0 {
            PLIC.complete(DMA_FATAL, 0);
        }
    }
}

pub(super) fn wait() -> Wake {
    loop {
        let pending = NOTIFIED.swap(0, Ordering::Acquire);
        if pending != 0 {
            return Wake(pending);
        }
        // Mask global dispatch across the last check and WFI. MEIE stays set,
        // so a pending request wakes the hart and traps when MIE is restored.
        machine::free(|| {
            if NOTIFIED.load(Ordering::Acquire) == 0 {
                asm::wfi();
            }
        });
    }
}
