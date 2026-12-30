//! Firmware must consume the current model ABI even without an RTL build.
use std::{path::Path, process::Command};

#[test]
fn checked_in_firmware_matches_all_schema_exports() -> std::io::Result<()> {
    let layout = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../firmware/src/layout");
    for view in ["records", "registers", "maps"] {
        let output = Command::new(env!("CARGO_BIN_EXE_pdma-fw-layout"))
            .arg(format!("--{view}"))
            .arg("--check")
            .arg(layout.join(format!("{view}.rs")))
            .output()?;
        assert!(
            output.status.success(),
            "{}",
            String::from_utf8_lossy(&output.stderr)
        );
    }
    Ok(())
}
