use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-env-changed=PDMA_BOARD");
    let path = PathBuf::from(env::var_os("PDMA_BOARD").unwrap_or_else(|| "platform.toml".into()));
    println!("cargo:rerun-if-changed={}", path.display());
    let board: toml::Value = fs::read_to_string(path)
        .unwrap()
        .parse()
        .expect("board TOML");
    let range = |name: &str| {
        let field = |key: &str| u32::try_from(board[name][key].as_integer().unwrap()).unwrap();
        let (start, size) = (field("base"), field("size"));
        assert!(size > 0 && start.is_multiple_of(4096) && size.is_multiple_of(4096));
        start..start.checked_add(size).expect("board address overflow")
    };
    let ram = range("hart");
    let pf = range("pf");
    assert!(
        ram.end <= pf.start || pf.end <= ram.start,
        "overlapping RAM"
    );
    println!("cargo:rustc-env=PF_BASE={}", pf.start);
    println!("cargo:rustc-env=PF_END={}", pf.end);

    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    fs::write(
        out.join("regions.x"),
        format!(
            "MEMORY {{ RAM (rwx) : ORIGIN = {:#x}, LENGTH = {:#x} }}\n",
            ram.start,
            ram.len()
        ),
    )
    .unwrap();
    println!("cargo:rustc-link-search={}", out.display());
    println!("cargo:rustc-link-search={}", env!("CARGO_MANIFEST_DIR"));
    println!("cargo:rerun-if-changed=memory.x");
    let script = if cfg!(feature = "mailbox-test") {
        println!("cargo:rerun-if-changed=mailbox-test.x");
        "mailbox-test.x"
    } else {
        "memory.x"
    };
    println!("cargo:rustc-link-arg=-T{script}");
}
