//! One RV32 hart. Terminus executes the loaded image from the shared RAM mapping.
#![forbid(unsafe_code)]

mod image;
mod peripheral;
mod ram;
use pdma_cosim_link::Irq;
use pdma_cosim_link::platform::{MMIO, PLIC, Platform};
use ram::Mapped;

use peripheral::{Link, Peripheral};
use terminus::devices::plic::Plic;
use terminus::{XLen, memory::region::Region, processor::ProcessorCfg, system::System};

fn main() {
    let elf = std::env::args()
        .nth(1)
        .expect("usage: pdma-iss FIRMWARE.elf");
    let mut machine = System::new("boot", &elf, 1_000_000, 32);
    machine.new_processor(ProcessorCfg {
        xlen: XLen::X32,
        enable_dirty: true,
        extensions: Box::new(['m', 'a', 'c']),
        freq: 1_000_000,
    });
    let memory = std::rc::Rc::new(Platform::from_env().expect("shared memory"));
    let layout = memory.layout;
    let ram = Region::io(
        0,
        layout.hart.size,
        Box::new(Mapped(ram::Area::Ram(memory.clone()))),
    );
    image::load(&elf, &ram, layout.hart);
    machine
        .register_memory("ram", layout.hart.base, &ram)
        .unwrap();
    let link = Link::accept(
        machine.intc().alloc_src(Irq::Request as usize),
        machine.intc().alloc_src(Irq::DmaFatal as usize),
    )
    .expect("connect to simulator");
    machine
        .register_device(
            "plic",
            PLIC.start,
            PLIC.end - PLIC.start,
            Plic::new(machine.intc()),
        )
        .unwrap();
    machine
        .register_device(
            "peripheral",
            MMIO.start,
            MMIO.end - MMIO.start,
            Peripheral {
                base: MMIO.start as u32,
                link: link.clone(),
            },
        )
        .unwrap();
    machine
        .register_device(
            "host",
            layout.pf.base,
            layout.pf.size,
            Mapped(ram::Area::Control(memory)),
        )
        .unwrap();
    machine.reset(vec![u64::MAX]).expect("reset to ELF entry");
    let hart = machine.processor(0).unwrap();
    // Only the mailbox exercise busy-waits while the simulator schedules
    // its asynchronous RPC. Bound ordinary boot and service as before.
    let steps = if std::env::var_os("PDMA_MAILBOX_TEST").is_some() {
        30_000_000
    } else {
        2_000_000
    };
    for _ in 0..steps {
        hart.step(1);
        if !link.advance(hart.state().wfi()) {
            println!("PDMA_ISS_COMPLETE");
            return;
        }
    }
    panic!(
        "firmware instruction budget exhausted at {:#x}",
        hart.state().pc()
    );
}
