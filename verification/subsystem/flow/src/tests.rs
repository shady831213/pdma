use super::*;
use std::sync::atomic::AtomicU32;
fn scenario(a: &str, b: &str, timeout: Duration) -> io::Result<()> {
    static NEXT: AtomicU32 = AtomicU32::new(0);
    let dir = env::temp_dir().join(format!(
        "managed-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let result = run(
        &dir,
        [
            ("iss", Command::new("sh").arg("-c").arg(a)),
            ("rtl", Command::new("sh").arg("-c").arg(b)),
        ],
        timeout,
        &AtomicBool::new(false),
    );
    assert!(!dir.join(SOCKET).exists());
    fs::remove_dir_all(dir).unwrap();
    result
}
#[test]
fn both_exit() {
    scenario("touch hart.sock", "exit 0", Duration::from_secs(2)).unwrap();
}
#[test]
fn failed_peer_terminates_blocked_process() {
    let err = scenario("sleep 60", "exit 7", Duration::from_secs(3)).unwrap_err();
    assert!(err.to_string().contains("rtl exited with exit status: 7"));
}
#[test]
fn timeout_cleans_up() {
    assert_eq!(
        scenario(
            "touch hart.sock; sleep 60",
            "sleep 60",
            Duration::from_millis(100)
        )
        .unwrap_err()
        .kind(),
        io::ErrorKind::TimedOut
    );
}

#[test]
fn reject_invalid_heap_before_starting_either_peer() {
    let layout = Layout::parse(
        "[hart]\nbase=0x70000000\nsize=0x80000\n[pf]\nbase=0x50000000\nsize=0x200000",
    )
    .unwrap();
    let check = |args: &str| {
        options::configure(
            &mut Command::new("rtl"),
            layout,
            args.split_whitespace().map(Into::into),
        )
    };
    check("--heap 0x501ff000 4096 --seed 91").unwrap();
    check("--seed 91 --random-heap").unwrap();
    for mode in ["fixed", "tied", "random", "target"] {
        check(&format!("--clocks {mode} --seed 91")).unwrap();
    }
    for args in [
        "--heap 0x501ff000 4097",
        "--heap 0x4fffffff 100",
        "--heap 0x50000000 0",
        "--heap 0x50000000 0xffffffff",
        "--heap 0x50000000 0x1000 --random-heap",
        "--random-heap --heap 0x50000000 0x1000",
        "--seed 91 --seed 123",
        "--seed 0",
        "--clocks",
        "--clocks bogus",
        "--clocks fixed --clocks random",
    ] {
        assert!(check(args).is_err(), "{args}");
    }
}

#[test]
fn reject_mismatched_context_profiles_before_starting_peers() {
    for (test, accepted, rejected) in [
        ("contexts", 3, 4),
        ("context_abort", 2, 1),
        ("context_fault", 3, 2),
        ("context_fatal", 3, 0),
        ("quiesce_wait", 0, 1),
        ("vf_concurrent", 0, 3),
    ] {
        options::check_scenario(test, accepted).unwrap();
        assert!(options::check_scenario(test, rejected).is_err(), "{test}");
    }
    for count in [0, 1, 3, 255] {
        options::check_scenario("quiesce_drain", count).unwrap();
        options::check_scenario("permissions", count).unwrap();
        options::check_scenario("publication", count).unwrap();
        options::check_scenario("throughput", count).unwrap();
        options::check_scenario("throughput_stalled", count).unwrap();
        assert!(options::check_scenario("unknown", count).is_err());
    }
}
