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
