//! One RV32 hart. Terminus owns its instruction/data RAM, ELF loading and ISA.
#![forbid(unsafe_code)]

mod image;
mod peripheral;

use peripheral::{Link, Peripheral};
use terminus::devices::plic::Plic;
use terminus::{XLen, memory::region::GHEAP, processor::ProcessorCfg, system::System};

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
    let ram = GHEAP.alloc(image::SIZE, 1).expect("reference RAM");
    image::load(&elf, &ram);
    machine.register_memory("ram", image::BASE, &ram).unwrap();
    let link = Link::accept(machine.intc().alloc_src(1)).expect("connect to simulator");
    machine
        .register_device("plic", 0x0c00_0000, 0x40_0000, Plic::new(machine.intc()))
        .unwrap();
    for (name, base, size) in [
        ("peripheral", 0x1000_0000, 0x0100_3000),
        ("host", 0x4000_0000, 0x0010_0000),
    ] {
        machine
            .register_device(
                name,
                u64::from(base),
                size,
                Peripheral {
                    base,
                    link: link.clone(),
                },
            )
            .unwrap();
    }
    machine.reset(vec![u64::MAX]).expect("reset to ELF entry");
    let hart = machine.processor(0).unwrap();
    for _ in 0..2_000_000 {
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
