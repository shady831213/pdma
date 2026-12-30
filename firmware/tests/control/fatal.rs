//! The PF observes events independently of request completion. Use the
//! model contract to read the queues produced by the bare-metal library.
mod events;
use super::*;
use ControlRequestOpcode::{AcquireChannel, ReleaseChannel, ResetChannel, ResetDma, ResetEvents};
use ControlResponseStatus::{DeviceFailed, InvalidState, NoResources, Success};
use pdma_model_contract::{
    control::{ControlEvent, ControlEventKind},
    dma::{DmaControl, DmaFatalCode, DmaRegisters},
    hw_components::control::EventRingErrorCode,
};
const STATE: u32 = DESC + Queue::EVENT_OFFSET as u32;
const PUBLISHED_EVENT: u32 = STATE + Ring::PRODUCER_OFFSET as u32;
const EVENT_BELL: u32 = CTRL + (Ctl::NOTIFICATION.offset() + Notify::EVENT.offset()) as u32;
const EVENT_ERROR: u32 = CTRL + (Ctl::NOTIFICATION.offset() + Notify::EVENT_ERROR.offset()) as u32;

fn admin() -> u32 {
    REG.dma + DmaRegisters::new(1).unwrap().admin().base() as u32
}
fn fatal() -> u32 {
    admin() + DmaControl::FATAL.offset() as u32
}
fn enable() -> u32 {
    admin() + DmaControl::IRQ_ENABLE.offset() as u32
}
fn dma_reset() -> u32 {
    admin() + DmaControl::RESET.offset() as u32
}

#[derive(Default)]
struct Port {
    board: Board,
    events: Vec<(u32, u32, u32)>,
    fail_write: Option<u32>,
    fail_while_draining: bool,
    new_fault: bool,
    busy: usize,
}

impl ManagementPort for Port {
    type Error = ();
    fn read(&mut self, address: u32) -> Result<u32, ()> {
        if self.busy > 0 && (address == dma_reset() || Some(address) == REG.channel_reset(0)) {
            assert_eq!(self.board.get(REG.windows), 0);
            self.busy -= 1;
            if self.fail_while_draining {
                self.fault();
            }
            if self.busy == 0 && address == dma_reset() {
                self.board.set(fatal(), if self.new_fault { 1 } else { 0 });
                self.board.set(enable(), 0);
            }
            return Ok(u32::from(self.busy > 0));
        }
        self.board.read(address)
    }
    fn write(&mut self, address: u32, value: u32) -> Result<(), ()> {
        if Some(address) == self.fail_write {
            return Err(());
        }
        if address == EVENT_BELL {
            assert_eq!(self.board.get(REG.windows), 0);
            if self.fail_while_draining {
                assert!(
                    self.busy > 0,
                    "fatal observation delayed until reset completion"
                );
            }
            self.events.push((
                self.board.get(PUBLISHED_EVENT),
                self.board.get(EVENT_ERROR),
                self.board.get(EVENT + ControlEvent::CODE_OFFSET as u32),
            ));
        }
        if address == dma_reset() || Some(address) == REG.channel_reset(0) {
            assert_eq!(self.board.get(REG.windows), 0);
            assert_eq!(self.busy, 0);
            self.busy = 3;
        }
        if address == REG.windows && value != 0 {
            assert_eq!(self.board.get(fatal()), 0);
        }
        if address == PUBLISHED {
            assert_eq!(self.busy, 0);
        }
        self.board.write(address, value)
    }
}
impl Port {
    fn fixture() -> (Self, Control) {
        let (mut board, c) = Board::start();
        board.set(PRODUCER, 0);
        board.set(STATE + Ring::CAPACITY_OFFSET as u32, 1);
        board.set(enable(), 1);
        (
            Self {
                board,
                ..Self::default()
            },
            c,
        )
    }
    fn fault(&mut self) {
        self.board.set(fatal(), DmaFatalCode::Internal.raw())
    }
    fn request(
        &mut self,
        c: &mut Control,
        op: ControlRequestOpcode,
        result: ControlResponseStatus,
    ) {
        let n = self.board.get(PRODUCER);
        let slot = (n % 2) * Request::RECORD_SIZE as u32;
        self.board
            .set(CMD + slot + Request::OPCODE_OFFSET as u32, op.raw());
        self.board.set(PRODUCER, n + 1);
        c.service(self).unwrap();
        assert_eq!(self.board.get(PUBLISHED), n + 1);
        assert_eq!(
            self.board.get(
                RESP + (n % 2) * Response::RECORD_SIZE as u32 + Response::STATUS_OFFSET as u32
            ),
            result.raw()
        );
        self.board.set(CONSUMER, n + 1);
    }
}

#[test]
fn fatal_closes_windows_and_publishes_once_even_with_response_backpressure() {
    let (mut p, mut c) = Port::fixture();
    p.board.set(
        DESC + Queue::RESPONSE_OFFSET as u32 + Ring::CAPACITY_OFFSET as u32,
        1,
    );
    p.board.set(PRODUCER, 1);
    c.service(&mut p).unwrap();
    assert_eq!(p.board.get(REG.windows), 1);
    p.board.set(PRODUCER, 2);
    p.fault();
    c.service(&mut p).unwrap();
    c.service(&mut p).unwrap();
    assert_eq!(p.board.get(REG.windows), 0);
    assert_eq!(p.board.get(CONSUMED), 1);
    assert_eq!(p.board.get(EVENT), ControlEventKind::DmaFatal.raw());
    assert_eq!(p.events, [(1, 0, DmaFatalCode::Internal.raw())]);
    p.board.set(CONSUMER, 1);
    c.service(&mut p).unwrap();
    assert_eq!(
        p.board.get(RESP + Response::STATUS_OFFSET as u32),
        DeviceFailed.raw()
    );
}

#[test]
fn sticky_before_attach_and_dma_recovery_preserve_grants() {
    let (mut p, mut c) = Port::fixture();
    p.board.set(CTRL + Config::ENABLE.offset() as u32, 0);
    p.fault();
    c.service(&mut p).unwrap();
    assert!(p.events.is_empty());
    p.board.set(CTRL + Config::ENABLE.offset() as u32, 1);
    p.request(&mut c, AcquireChannel, DeviceFailed);
    assert_eq!(p.events, [(1, 0, 1)]);
    p.request(&mut c, ResetDma, Success);
    assert_eq!(p.board.get(enable()), 1);
    p.request(&mut c, AcquireChannel, Success);
    p.request(&mut c, ResetEvents, InvalidState);
    p.fail_write = Some(EVENT); // Full must be detected before entry storage.
    p.fault();
    p.request(&mut c, ReleaseChannel, DeviceFailed);
    assert_eq!(
        p.events,
        [
            (1, 0, 1),
            (1, u32::from(EventRingErrorCode::Overflow.raw()), 1)
        ]
    );
    p.request(&mut c, ResetDma, Success);
    assert_eq!(p.board.get(REG.windows), 0);
    assert_eq!(
        p.board.get(EVENT_ERROR),
        u32::from(EventRingErrorCode::Overflow.raw())
    );
    p.request(&mut c, AcquireChannel, NoResources);
    p.request(&mut c, ResetChannel, Success);
    assert_eq!(p.board.get(REG.windows), 1);
    p.fault();
    p.request(&mut c, ResetChannel, DeviceFailed);
    assert_eq!(p.events.len(), 2);
    p.fail_write = None;
    p.board.set(PUBLISHED_EVENT, 0);
    p.request(&mut c, ResetEvents, Success);
    assert_eq!(p.board.get(EVENT_ERROR), 0);
    assert_eq!(p.board.get(PUBLISHED_EVENT), 0);
    p.new_fault = true;
    p.request(&mut c, ResetDma, DeviceFailed);
    assert_eq!(p.events.len(), 3);
}

#[test]
fn fault_during_an_accepted_reset_or_release_never_reopens_or_frees_the_grant() {
    for op in [ResetChannel, ReleaseChannel] {
        let (mut p, mut c) = Port::fixture();
        p.request(&mut c, AcquireChannel, Success);
        p.fail_while_draining = true;
        p.request(&mut c, op, DeviceFailed);
        assert_eq!(p.events, [(1, 0, 1)]);
        p.fail_while_draining = false;
        p.request(&mut c, ResetDma, Success);
        p.request(&mut c, AcquireChannel, NoResources);
    }
}

#[test]
fn global_recovery_keeps_the_foreign_grant_closed_until_its_owner_resets() {
    use pdma_model_contract::hw_components::windows::WindowControl;
    let (mut port, _) = Port::fixture();
    let mut control = Control::new(REG, CTRL, DESC..END, 1, 2).unwrap();
    // Slot zero targets the VF. Slot one targets the PF through the same queue.
    port.board.set(CMD + Request::FUNCTION_OFFSET as u32, 1);
    port.request(&mut control, AcquireChannel, Success);
    port.fault();
    control.service(&mut port).unwrap();
    port.request(&mut control, ResetDma, Success);
    assert_eq!(port.board.get(REG.windows), 0);

    port.request(&mut control, AcquireChannel, NoResources);
    port.request(
        &mut control,
        ReleaseChannel,
        ControlResponseStatus::PermissionDenied,
    );
    assert_eq!(port.board.get(REG.windows), 0);
    port.request(&mut control, ResetChannel, Success);
    assert_eq!(
        port.board
            .get(REG.windows + WindowControl::OWNER.offset() as u32),
        1
    );
    assert_eq!(port.board.get(REG.windows), 1);
}
