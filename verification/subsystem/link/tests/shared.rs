use pdma_cosim_link::platform::{Layout, Platform};
use std::fs::File;

#[test]
fn two_peers_see_the_same_bytes_and_no_adjacent_region() {
    let path = std::env::temp_dir().join(format!("pdma-shared-test-{}", std::process::id()));
    let file = File::create_new(&path).unwrap();
    let layout =
        Layout::parse(include_str!("../../../../firmware/reference/platform.toml")).unwrap();
    layout.initialize(&file).unwrap();
    let a = Platform::open(&path, layout).unwrap();
    let b = Platform::open(&path, layout).unwrap();
    std::fs::remove_file(path).unwrap();
    assert!(a.host().is_err());
    a.set_host_enabled(true);
    a.host()
        .unwrap()
        .write(4, &0x12345678_u32.to_le_bytes())
        .unwrap();
    b.host().unwrap().write(5, &[0xff, 0x88]).unwrap();
    let mut value = [0; 4];
    a.host().unwrap().read(4, &mut value).unwrap();
    assert_eq!(value, [0x78, 0xff, 0x88, 0x12]);
    b.ram().read(4, &mut value).unwrap();
    assert_eq!(value, [0; 4]);
    assert!(
        a.host()
            .unwrap()
            .write(layout.pf.size - 1, &[1, 2])
            .is_err()
    );
    assert!(a.ram().read(u64::MAX, &mut value).is_err());
    assert!(layout.pf.offset(layout.pf.base - 1).is_err());
    b.set_host_enabled(false);
    assert!(a.host().is_err());
}
