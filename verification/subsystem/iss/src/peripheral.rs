//! The CPU owns the only outstanding load/store. A pulse may arrive during
//! that operation, between instructions or while WFI has stopped execution.
use pdma_cosim_link::{Irq, Message, SOCKET};
use std::{
    io,
    os::unix::net::{UnixListener, UnixStream},
    rc::Rc,
    sync::mpsc::{self, Receiver},
    thread,
};
use terminus::{irq::IrqVecSender, memory::prelude::*};

pub struct Link {
    outbound: UnixStream,
    inbox: Receiver<Message>,
    request: IrqVecSender,
    fatal: IrqVecSender,
}

impl Link {
    pub fn accept(request: IrqVecSender, fatal: IrqVecSender) -> io::Result<Rc<Self>> {
        let listener = UnixListener::bind(SOCKET)?;
        let (socket, _) = listener.accept()?;
        Self::attach(socket, request, fatal)
    }

    fn attach(
        socket: UnixStream,
        request: IrqVecSender,
        fatal: IrqVecSender,
    ) -> io::Result<Rc<Self>> {
        let (tx, inbox) = mpsc::sync_channel(32);
        let inbound = socket.try_clone()?;
        thread::spawn(move || {
            while let Ok(message) = Message::receive(&inbound) {
                if tx.send(message).is_err() {
                    break;
                }
            }
        });
        Ok(Rc::new(Self {
            outbound: socket,
            inbox,
            request,
            fatal,
        }))
    }
    fn interrupt(&self, irq: Irq) {
        match irq {
            Irq::Request => &self.request,
            Irq::DmaFatal => &self.fatal,
        }
        .send()
        .expect("external interrupt");
        Message::Delivered(irq)
            .send(&self.outbound)
            .expect("PLIC delivery observation");
    }

    fn exchange(&self, op: Message) -> Result<u32, String> {
        op.send(&self.outbound).map_err(|e| e.to_string())?;
        loop {
            match self.inbox.recv().map_err(|e| e.to_string())? {
                Message::Interrupt(irq) => self.interrupt(irq),
                Message::Reply(data) => return Ok(data),
                other => return Err(format!("unexpected reply {other:?}")),
            }
        }
    }

    /// Sleep only while the simulated hart waits at WFI. Interrupt dispatch stays on the thread that owns the hart.
    pub fn advance(&self, sleeping: bool) -> bool {
        if sleeping {
            Message::Sleeping
                .send(&self.outbound)
                .expect("WFI observation");
        }
        let message = if sleeping {
            self.inbox.recv().expect("lost simulator at WFI")
        } else {
            match self.inbox.try_recv() {
                Ok(msg) => msg,
                Err(mpsc::TryRecvError::Empty) => return true,
                Err(mpsc::TryRecvError::Disconnected) => panic!("lost simulator"),
            }
        };
        match message {
            Message::Interrupt(irq) => {
                self.interrupt(irq);
                true
            }
            Message::Stop if sleeping => {
                Message::Stopped
                    .send(&self.outbound)
                    .expect("stop acknowledgement");
                false
            }
            other => panic!("unexpected processor event {other:?}"),
        }
    }
}

#[derive_io(Bytes)]
pub struct Peripheral {
    pub base: u32,
    pub link: Rc<Link>,
}

impl Peripheral {
    fn address(&self, offset: u64) -> Result<u32, String> {
        let address = u32::try_from(offset)
            .ok()
            .and_then(|x| self.base.checked_add(x))
            .ok_or("unmapped address")?;
        if !address.is_multiple_of(4) {
            return Err("unaligned external access".into());
        }
        Ok(address)
    }
}

impl BytesAccess for Peripheral {
    fn write(&self, address: &u64, bytes: &[u8]) -> Result<usize, String> {
        let word = bytes.try_into().map_err(|_| "expected a 32-bit write")?;
        self.link.exchange(Message::Write(
            self.address(*address)?,
            u32::from_le_bytes(word),
        ))?;
        Ok(bytes.len())
    }
    fn read(&self, address: &u64, bytes: &mut [u8]) -> Result<usize, String> {
        if bytes.len() != 4 {
            return Err("expected a 32-bit read".into());
        }
        let word = self.link.exchange(Message::Read(self.address(*address)?))?;
        bytes.copy_from_slice(&word.to_le_bytes());
        Ok(bytes.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use terminus::irq::IrqVec;
    #[test]
    fn pulse_in_flight_cannot_steal_the_load_reply() {
        let (cpu, rtl) = UnixStream::pair().unwrap();
        let lines = IrqVec::new(2);
        lines.set_enable_uncheck(0, true);
        lines.set_enable_uncheck(1, true);
        let link = Link::attach(cpu, lines.sender(0).unwrap(), lines.sender(1).unwrap()).unwrap();
        let responder = thread::spawn(move || {
            assert_eq!(Message::receive(&rtl).unwrap(), Message::Read(0x4000));
            for irq in [Irq::DmaFatal, Irq::Request] {
                Message::Interrupt(irq).send(&rtl).unwrap();
                assert_eq!(Message::receive(&rtl).unwrap(), Message::Delivered(irq));
            }
            Message::Reply(0xaabbccdd).send(&rtl).unwrap();
        });
        assert_eq!(link.exchange(Message::Read(0x4000)).unwrap(), 0xaabbccdd);
        assert!(lines.pending_uncheck(0));
        assert!(lines.pending_uncheck(1));
        responder.join().unwrap();
    }
}
