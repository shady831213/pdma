//! Exports the DMA or management SV records.
pub mod output;
pub mod subsystem;
/// Schema-backed application assembly.
pub mod sv_records;
const HELP: &str = "Usage: pdma-sv-records [--subsystem] [--write FILE | --check FILE | --help]\nWithout arguments, writes the generated text to stdout.\n";
fn main() -> Result<(), Box<dyn std::error::Error>> {
    output::select(HELP, sv_records::generate, sv_records::subsystem)
}
