//! Generate allocation-free Rust definitions for the management port.
/// Firmware-specific Rust backend and management schema selection.
pub mod fw_layout;
pub mod output;
pub mod subsystem;

const HELP: &str = "Usage: pdma-fw-layout (--records | --registers | --maps) [--write FILE | --check FILE | --help]\n";

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args_os().skip(1);
    match args.next().as_deref().and_then(std::ffi::OsStr::to_str) {
        Some("--records") => output::publish(HELP, args, fw_layout::records),
        Some("--maps") => output::publish(HELP, args, fw_layout::maps),
        Some("--registers") => output::publish(HELP, args, fw_layout::registers),
        Some("--help") => {
            print!("{HELP}");
            Ok(())
        }
        _ => Err(HELP.into()),
    }
}
