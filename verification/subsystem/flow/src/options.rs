//! Only the test heap moves between runs. The two physical windows are
//! fixed when the reference firmware is linked.
use pdma_cosim_link::platform::Layout;
use std::{ffi::OsString, io, process::Command};

fn invalid() -> io::Error {
    io::Error::other("expected [--seed N] [--random-heap | --heap BASE SIZE]")
}

fn number(arg: Option<OsString>) -> io::Result<u32> {
    let s = arg.and_then(|a| a.into_string().ok()).ok_or_else(invalid)?;
    match s.strip_prefix("0x") {
        Some(hex) => u32::from_str_radix(hex, 16),
        None => s.parse(),
    }
    .map_err(|_| invalid())
}

pub fn configure(
    rtl: &mut Command,
    layout: Layout,
    mut args: impl Iterator<Item = OsString>,
) -> io::Result<()> {
    rtl.arg(format!("+pf_base={:x}", layout.pf.base))
        .arg(format!("+pf_size={:x}", layout.pf.size));
    let mut seed = None;
    let mut heap = false;
    while let Some(arg) = args.next() {
        match arg.to_str() {
            Some("--seed") if seed.is_none() => {
                let n = number(args.next())?;
                if !(1..1_000_000_000).contains(&n) {
                    return Err(invalid());
                }
                seed = Some(n);
            }
            Some("--random-heap") if !heap => {
                heap = true;
                rtl.arg("+random_heap");
            }
            Some("--heap") if !heap => {
                heap = true;
                let base = number(args.next())?;
                let size = number(args.next())?;
                // Reject bad CLI ranges before spawning a hart that would wait
                // for a simulator connection. UVM also checks test overrides.
                let offset = layout.pf.offset(base.into())?;
                if size == 0 || u64::from(size) > layout.pf.size - offset {
                    return Err(io::Error::other("heap outside PF memory or empty"));
                }
                rtl.arg(format!("+heap_base={base:x}"))
                    .arg(format!("+heap_size={size:x}"));
            }
            _ => return Err(invalid()),
        }
    }
    if let Some(seed) = seed {
        rtl.arg(format!("+ntb_random_seed={seed}"));
    }
    Ok(())
}
