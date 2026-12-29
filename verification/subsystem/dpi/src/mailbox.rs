//! vhost supplies the SV method dispatcher. Its mailbox_rs transport accepts
//! a byte-addressable guest space, including naturally atomic queue cursors.
use super::memory::shared;
use futures::future::{Either, join_all, select};
use std::{
    cell::RefCell,
    future::Future,
    pin::Pin,
    sync::{Arc, Mutex},
    task::{Context, Poll, Waker},
};
use vhost::mailbox_rs::mb_std::{MBChannelShareMemBuilder, MBShareMem};

struct HartRam;
impl MBShareMem for HartRam {
    fn read(&self, addr: u32, data: &mut [u8]) -> usize {
        let offset = shared()
            .layout
            .hart
            .offset(addr.into())
            .expect("mailbox RAM address");
        shared().ram().read(offset, data).expect("mailbox read");
        data.len()
    }
    fn write(&mut self, addr: u32, data: &[u8]) -> usize {
        let offset = shared()
            .layout
            .hart
            .offset(addr.into())
            .expect("mailbox RAM address");
        shared().ram().write(offset, data).expect("mailbox write");
        data.len()
    }
}

async fn serve() -> Result<(), String> {
    // Terminus is the sole ELF loader. Resolve .mailbox from that exact ELF.
    let config = "core0: { space: ram, elf: '$PDMA_COSIM_ELF', load: false, mb_id: 0 }";
    let spaces = [("ram".to_owned(), Arc::new(Mutex::new(HartRam)))].into();
    let system = MBChannelShareMemBuilder::from_str(config, spaces)?
        .cfg_channels()?
        .build();
    let server = join_all(system.serve(|_| {}));
    let wake = Box::pin(system.wake(|| false));
    match select(server, wake).await {
        Either::Left((result, _)) if result == [("core0".to_owned(), 0)] => Ok(()),
        Either::Left((result, _)) => Err(format!("firmware mailbox exit {result:?}")),
        Either::Right(_) => Err("mailbox waker stopped".into()),
    }
}
type Service = Pin<Box<dyn Future<Output = Result<(), String>>>>;
thread_local! {
    static SERVER:RefCell<Service>=RefCell::new(Box::pin(serve()));
}

// SAFETY: unique integer-only export. Poll on the simulator thread so that
// vhost can call back into the current SV scope. Stop polling at completion.
#[expect(unsafe_code)]
#[unsafe(no_mangle)]
pub extern "C" fn pdma_mailbox_poll() -> i32 {
    // The upstream ELF loader can panic on a missing .mailbox section.
    // Convert that failure on the Rust side before returning through DPI.
    std::panic::catch_unwind(|| {
        SERVER.with(|s| {
            match s
                .borrow_mut()
                .as_mut()
                .poll(&mut Context::from_waker(Waker::noop()))
            {
                Poll::Pending => 0,
                Poll::Ready(Ok(())) => 1,
                Poll::Ready(Err(e)) => {
                    eprintln!("{e}");
                    -1
                }
            }
        })
    })
    .unwrap_or(-1)
}
