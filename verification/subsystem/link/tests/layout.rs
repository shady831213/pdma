use pdma_cosim_link::platform::{Layout, Platform};

fn profile(hart: &str, pf: &str, bytes: &str) -> String {
    format!("[hart]\nbase={hart}\nsize=0x10000\n[pf]\nbase={pf}\nsize={bytes}\n")
}

#[test]
fn relocated_ram_and_pf_have_independent_bounds_and_storage() {
    let layout = Layout::parse(&profile("0x70000000", "0x90000000", "0x20000")).unwrap();
    let file = tempfile::NamedTempFile::new().unwrap();
    layout.initialize(file.as_file()).unwrap();
    let a = Platform::open(file.path(), layout).unwrap();
    let b = Platform::open(file.path(), layout).unwrap();
    assert_eq!(a.layout.pf.offset(0x9001ffff).unwrap(), 0x1ffff);
    assert!(a.layout.pf.offset(0x90020000).is_err());
    assert!(a.layout.pf.offset(0x40000000).is_err());
    a.ram().write(0xfffc, &[7; 4]).unwrap();
    a.pf().write(0xfffc, &[9; 4]).unwrap();
    let mut data = [0; 4];
    b.ram().read(0xfffc, &mut data).unwrap();
    assert_eq!(data, [7; 4]);
    assert!(b.ram().read(0xfffd, &mut data).is_err());
    assert!(b.host().is_err());
    a.set_host_enabled(true);
    b.host().unwrap().read(0xfffc, &mut data).unwrap();
    assert_eq!(data, [9; 4]);
    file.as_file().set_len(4096).unwrap();
    assert!(Platform::open(file.path(), layout).is_err());
}

#[test]
fn invalid_regions_are_rejected_before_launch() {
    for (base, size) in [
        ("0x70000000", "0x20000"),
        ("0x6ffff000", "0x2000"),
        ("0x11000000", "0x1000"),
        ("0x11003000", "0x1000"),
        ("0xc001000", "0x2000"),
        ("0x40100001", "0x2000"),
        ("0x40000000", "0"),
        ("0x40000000", "0xfff"),
        ("0xfffff000", "0x2000"),
    ] {
        assert!(
            Layout::parse(&profile("0x70000000", base, size)).is_err(),
            "{base} {size}"
        );
    }
}
