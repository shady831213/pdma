#![forbid(unsafe_code)]
use crossbeam_queue::ArrayQueue;
use pdma_cosim_link::{Message, SOCKET};
use std::{
    io,
    os::unix::net::UnixStream,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
        mpsc::{Receiver, SyncSender, sync_channel},
    },
    thread,
    time::Duration,
};

struct Incoming {
    queue: ArrayQueue<Message>,
    failed: AtomicBool,
}
pub(crate) struct Bridge {
    incoming: Arc<Incoming>,
    tx: SyncSender<Message>,
}
impl Bridge {
    pub fn start() -> Self {
        Self::with_connection(|| {
            loop {
                match UnixStream::connect(SOCKET) {
                    Err(e)
                        if matches!(
                            e.kind(),
                            io::ErrorKind::NotFound | io::ErrorKind::ConnectionRefused
                        ) =>
                    {
                        thread::sleep(Duration::from_millis(5))
                    }
                    result => return result,
                }
            }
        })
    }
    fn with_connection(connect: impl FnOnce() -> io::Result<UnixStream> + Send + 'static) -> Self {
        let (tx, rx) = sync_channel(64);
        let incoming = Arc::new(Incoming {
            queue: ArrayQueue::new(4),
            failed: AtomicBool::new(false),
        });
        let state = incoming.clone();
        thread::spawn(move || {
            if let Err(e) = connect().and_then(|socket| state.run(socket, rx)) {
                eprintln!("hart link: {e}");
                state.failed.store(true, Ordering::Release);
            }
        });
        Self { incoming, tx }
    }
    pub fn poll(&self) -> Result<Option<Message>, ()> {
        if self.incoming.failed.load(Ordering::Acquire) {
            return Err(());
        }
        Ok(self.incoming.queue.pop())
    }
    pub fn post(&self, message: Message) -> bool {
        self.tx.try_send(message).is_ok()
    }
}
impl Incoming {
    fn run(&self, socket: UnixStream, rx: Receiver<Message>) -> io::Result<()> {
        let out = socket.try_clone()?;
        thread::spawn(move || {
            for msg in rx {
                if msg.send(&out).is_err() {
                    let _ = out.shutdown(std::net::Shutdown::Both);
                    break;
                }
                if msg == Message::Stop {
                    break;
                }
            }
        });
        loop {
            let msg = Message::receive(&socket)?;
            self.queue
                .push(msg)
                .map_err(|_| io::Error::other("too many outstanding hart messages"))?;
            if msg == Message::Stopped {
                return Ok(());
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn silent_hart_cannot_stop_polling_or_interrupt_delivery() {
        let (hart, rtl) = UnixStream::pair().unwrap();
        hart.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
        let bridge = Bridge::with_connection(move || Ok(rtl));
        for _ in 0..10000 {
            assert_eq!(bridge.poll(), Ok(None));
        }
        assert!(bridge.post(Message::Interrupt(pdma_cosim_link::Irq::Request)));
        assert_eq!(
            Message::receive(&hart).unwrap(),
            Message::Interrupt(pdma_cosim_link::Irq::Request)
        );
        Message::Stopped.send(&hart).unwrap();
        let start = std::time::Instant::now();
        while bridge.poll().unwrap() != Some(Message::Stopped) {
            assert!(start.elapsed() < Duration::from_secs(3));
            thread::yield_now();
        }
    }

    #[test]
    fn backpressure_on_a_dead_peer_fails_instead_of_blocking_the_simulator() {
        let (hart, rtl) = UnixStream::pair().unwrap();
        let bridge = Bridge::with_connection(move || Ok(rtl));
        drop(hart);
        assert!((0..1000).any(|_| !bridge.post(Message::Interrupt(pdma_cosim_link::Irq::Request))));
    }
}
