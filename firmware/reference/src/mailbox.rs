//! Verification image only. Pass a live stack word to the testbench. The
//! synchronous call keeps it alive while the host checks and replaces it.
use core::sync::atomic::{AtomicU32, Ordering};
use vfw_mailbox::{mailbox_init, mb_call, mb_exit, mb_sender};

pub(super) fn exercise() -> bool {
    mailbox_init();
    let mut sender = mb_sender();
    for id in 0..8u32 {
        let word = AtomicU32::new(0x6192_8400 ^ id);
        let args = [
            word.as_ptr() as usize,
            id as usize,
            super::interrupt::COUNT.as_ptr() as usize,
        ];
        let reply = mb_call(
            &mut sender,
            c"check_stack".as_ptr().cast(),
            args.len(),
            args.as_ptr(),
        );
        if reply != (0xffa0_0000 | id) || word.load(Ordering::Acquire) != (0xabcd_8000 | id) {
            mb_exit(&mut sender, 11);
            return false;
        }
    }
    mb_exit(&mut sender, 0);
    true
}
