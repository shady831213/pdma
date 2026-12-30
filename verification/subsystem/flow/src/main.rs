//! Own the simulation directory and both process groups, including on timeout.
#![forbid(unsafe_code)]
use nix::{
    sys::signal::{Signal, killpg},
    unistd::Pid,
};
use pdma_cosim_link::{
    SOCKET,
    platform::{BOARD_ENV, FILE_ENV, Layout},
};
mod options;
use std::{
    env,
    fs::{self, File},
    io,
    os::unix::process::CommandExt,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    thread,
    time::{Duration, Instant},
};

struct Peer {
    child: Child,
    name: &'static str,
}
impl Peer {
    fn start(name: &'static str, cmd: &mut Command, dir: &Path) -> io::Result<Self> {
        let file = File::create(dir.join(format!("{name}.log")))?;
        let child = cmd
            .current_dir(dir)
            .stdin(Stdio::null())
            .stdout(file.try_clone()?)
            .stderr(file)
            .process_group(0)
            .spawn()?;
        Ok(Self { name, child })
    }
    fn finished(&mut self) -> io::Result<bool> {
        match self.child.try_wait()? {
            Some(status) if status.success() => Ok(true),
            Some(status) => Err(io::Error::other(format!(
                "{} exited with {status}",
                self.name
            ))),
            None => Ok(false),
        }
    }
}
impl Drop for Peer {
    fn drop(&mut self) {
        let group = Pid::from_raw(self.child.id() as i32);
        if killpg(group, Signal::SIGTERM).is_ok() {
            for _ in 0..50 {
                let _ = self.child.try_wait();
                if killpg(group, None).is_err() {
                    return;
                }
                thread::sleep(Duration::from_millis(20));
            }
            let _ = killpg(group, Signal::SIGKILL);
        }
        let _ = self.child.wait();
    }
}

fn run<'a>(
    dir: &Path,
    commands: impl IntoIterator<Item = (&'static str, &'a mut Command)>,
    timeout: Duration,
    interrupted: &AtomicBool,
) -> io::Result<()> {
    fs::create_dir(dir)?;
    let result = (|| {
        let mut children = Vec::new();
        for (name, cmd) in commands {
            children.push(Peer::start(name, cmd, dir)?);
        }
        let now = Instant::now();
        loop {
            if interrupted.load(Ordering::Relaxed) {
                return Err(io::ErrorKind::Interrupted.into());
            }
            let mut done = true;
            for child in &mut children {
                done &= child.finished()?;
            }
            if done {
                return Ok(());
            }
            if now.elapsed() >= timeout {
                return Err(io::ErrorKind::TimedOut.into());
            }
            thread::sleep(Duration::from_millis(10));
        }
    })();
    match fs::remove_file(dir.join(SOCKET)) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
        _ => {}
    }
    result
}

fn main() -> io::Result<()> {
    let mut args = env::args_os().skip(1);
    let mut path = || {
        args.next()
            .map(PathBuf::from)
            .ok_or_else(|| io::Error::other("expected DIR SIMULATOR ISS ELF TEST TIMEOUT"))
    };
    let dir = path()?;
    let mut rtl = Command::new(path()?.canonicalize()?);
    let mut iss = Command::new(path()?.canonicalize()?);
    let elf = path()?.canonicalize()?;
    iss.arg(&elf);
    rtl.env("PDMA_COSIM_ELF", &elf);
    let test = args.next().unwrap_or_default();
    if !matches!(
        test.to_str(),
        Some(
            "boot"
                | "control"
                | "permissions"
                | "mailbox"
                | "dma"
                | "lifecycle"
                | "ownership"
                | "vf_dma"
                | "vf_peer"
                | "vf_concurrent"
                | "channel_error"
                | "fatal"
                | "fatal_drain"
                | "fatal_release"
        )
    ) {
        return Err(io::Error::other("unknown test"));
    }
    iss.env_remove("PDMA_MAILBOX_TEST");
    if test == "mailbox" {
        iss.env("PDMA_MAILBOX_TEST", "1");
    }
    rtl.arg(format!("+UVM_TESTNAME={}_test", test.to_string_lossy()));
    let secs = args
        .next()
        .and_then(|s| s.to_str()?.parse::<u64>().ok())
        .filter(|s| *s > 0)
        .ok_or_else(|| io::Error::other("expected positive timeout"))?;
    let interrupted = Arc::new(AtomicBool::new(false));
    let flag = interrupted.clone();
    ctrlc::set_handler(move || flag.store(true, Ordering::Relaxed)).map_err(io::Error::other)?;
    // Created on the simulation host. Drop peers before unlinking the file.
    let shared = tempfile::NamedTempFile::new()?;
    let board = fs::read_to_string(elf.with_file_name("platform.toml"))?;
    let layout = Layout::parse(&board)?;
    options::configure(&mut rtl, layout, args)?;
    layout.initialize(shared.as_file())?;
    rtl.env(BOARD_ENV, &board);
    iss.env(BOARD_ENV, &board);
    rtl.env(FILE_ENV, shared.path());
    iss.env(FILE_ENV, shared.path());
    let mut peers = Vec::new();
    if test != "permissions" {
        peers.push(("iss", &mut iss));
    }
    peers.push(("rtl", &mut rtl));
    run(&dir, peers, Duration::from_secs(secs), &interrupted)
}

#[cfg(test)]
mod tests;
