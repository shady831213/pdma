//! Exports Veryl layouts for the DMA and its surrounding hardware.
pub mod output;
/// Schema-backed application assembly.
pub mod rtl_layout;
pub mod subsystem;
const HELP: &str = "Usage: pdma-rtl-layout [--subsystem] [--write FILE | --check FILE | --help]\nWithout arguments, writes the generated text to stdout.\n";
fn main() -> Result<(), Box<dyn std::error::Error>> {
    output::select(HELP, rtl_layout::generate, rtl_layout::subsystem)
}
