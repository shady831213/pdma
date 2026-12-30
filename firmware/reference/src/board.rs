//! The reference platform maps strongly ordered device registers and uncached PF memory.
//! It has one hart and no IPI controller.
use pdma_firmware::{ManagementPort, Registers, layout::DmaControl};
use vfw_core::arch::{
    self,
    rv::{riscv::register::mtvec::TrapMode, standard::trap},
};

pub(super) const REGISTERS: Registers = Registers {
    dma: 0x1000_0000,
    firmware: 0x1100_0000,
    windows: 0x1100_1000,
    contexts: 0x1100_3000,
};

/// PF 0 is the sole manager. Both PF 0 and VF 1 can own Work channels.
pub(super) const FUNCTIONS: u32 = 2;
pub(super) const CONTROL: u32 = 0x1100_2000;
const fn address(value: &str) -> u32 {
    match u32::from_str_radix(value, 10) {
        Ok(n) => n,
        Err(_) => panic!("invalid board address"),
    }
}

pub(super) const HOST: core::ops::Range<u32> = address(env!("PF_BASE"))..address(env!("PF_END"));

#[derive(Default)]
pub(super) struct Port {
    pub(super) channels: u32,
}

impl Port {
    fn global(&self, address: u32, offset: u32) -> bool {
        REGISTERS.dma_control(offset) == Some(address)
    }
    fn channel_reset(&self, address: u32) -> bool {
        (0..self.channels).any(|id| REGISTERS.channel_reset(id) == Some(address))
    }
}

impl ManagementPort for Port {
    type Error = ();

    fn read(&mut self, address: u32) -> Result<u32, ()> {
        if !address.is_multiple_of(4)
            || !(address == REGISTERS.dma
                || self.global(address, DmaControl::FATAL_OFFSET)
                || self.global(address, DmaControl::RESET_OFFSET)
                || self.channel_reset(address)
                || (CONTROL..REGISTERS.contexts + 0x1000).contains(&address)
                || HOST.contains(&address))
        {
            return Err(());
        }
        // SAFETY: the sole hart maps these aligned words outside Rust RAM.
        // The PF keeps shared memory mapped throughout this session.
        vfw_core::arch::rv::riscv::asm::fence();
        Ok(unsafe { core::ptr::read_volatile(address as *const u32) })
    }

    fn write(&mut self, address: u32, value: u32) -> Result<(), ()> {
        if !address.is_multiple_of(4)
            || !(self.channel_reset(address)
                || self.global(address, DmaControl::IRQ_ENABLE_OFFSET)
                || self.global(address, DmaControl::RESET_OFFSET)
                || (REGISTERS.firmware..REGISTERS.contexts + 0x1000).contains(&address)
                || HOST.contains(&address))
        {
            return Err(());
        }
        vfw_core::arch::rv::riscv::asm::fence();
        // SAFETY: only aligned, mapped external words can reach this access.
        // Shared words are uncached and have no Rust references.
        // Access faults trap to the board's fail-stop handler.
        unsafe { core::ptr::write_volatile(address as *mut u32, value) };
        Ok(())
    }
}

pub(super) fn idle() -> ! {
    loop {
        vfw_core::arch::rv::riscv::asm::wfi();
    }
}

extern "C" fn fault(_: &mut arch::FlowContext) {
    idle()
}

// SAFETY: the only definition of vfw's boot-hart hook, called with interrupts off.
#[unsafe(no_mangle)]
pub extern "C" fn __boot_core_init() {
    // SAFETY: the sole hart installs its vector before entering application code.
    unsafe { arch::register_exception_handler(fault) };
    trap::init_trap(TrapMode::Direct);
}

// SAFETY: vfw owns these ABI names. This image has exactly one hart. There is
// no peer to send an IPI to and the program never joins or spawns other harts.
#[unsafe(no_mangle)]
pub extern "C" fn __wait_ipi() {
    idle()
}

// SAFETY: unique vfw single-hart hook, as above.
#[unsafe(no_mangle)]
pub extern "C" fn __send_ipi(_: usize) {}

// SAFETY: unique vfw single-hart hook, as above.
#[unsafe(no_mangle)]
pub extern "C" fn __clear_ipi(_: usize) {}

// SAFETY: unique terminal hook for vfw's return and panic paths.
#[unsafe(no_mangle)]
pub extern "C" fn __exit(_: u32) -> ! {
    idle()
}
