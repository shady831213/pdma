//! The pinned System loader visits every program header, including RISC-V
//! attributes at address zero. Map only PT_LOAD segments into the hart's RAM.
use terminus::memory::region::{BytesAccess, Region};
use xmas_elf::{ElfFile, program::Type};

pub const BASE: u64 = 0x8000_0000;
pub const SIZE: u64 = 256 * 1024;

pub fn load(path: &str, ram: &Region) {
    let image = std::fs::read(path).expect("firmware image");
    let file = ElfFile::new(&image).expect("valid ELF");
    let entry = file.header.pt2.entry_point();
    let mut valid_entry = false;
    for segment in file.program_iter() {
        if segment.get_type() != Ok(Type::Load) {
            continue;
        }
        let start = segment.virtual_addr();
        let end = start.checked_add(segment.mem_size()).unwrap();
        assert!(
            start >= BASE && end <= BASE + SIZE,
            "segment outside CPU RAM"
        );
        assert!(segment.file_size() <= segment.mem_size());
        let offset = segment.offset();
        let limit = offset.checked_add(segment.file_size()).unwrap();
        let bytes = &image[offset as usize..limit as usize];
        let mut contents = vec![0; segment.mem_size() as usize];
        contents[..bytes.len()].copy_from_slice(bytes);
        BytesAccess::write(ram, &(start - BASE), &contents).expect("load RAM");
        valid_entry |=
            segment.flags().is_execute() && (start..start + segment.file_size()).contains(&entry);
    }
    assert!(valid_entry, "entry must be in executable RAM");
}
