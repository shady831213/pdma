//! Check the embedded transport against the software-visible contract.
mod contexts;
mod fatal;
mod lifecycle;
use pdma_firmware::{Control, ControlError, ManagementPort, Registers};
use pdma_model_contract::{
    control::{
        ControlQueue as Queue, ControlRequest as Request, ControlRequestOpcode,
        ControlResponse as Response, ControlResponseStatus, ControlRingState as Ring,
    },
    hw_components::control::{
        ControlConfiguration as Config, ControlNotificationRegisters as Notify,
        ControlRegisters as Ctl,
    },
};
use std::collections::BTreeMap;

const REG: Registers = Registers {
    dma: 0,
    firmware: 0x1000,
    windows: 0x2000,
    contexts: 0x4000,
};
const CTRL: u32 = 0x3000;
const DESC: u32 = 0x10000;
const CMD: u32 = 0x11000;
const RESP: u32 = 0x12000;
const EVENT: u32 = 0x13000;
const END: u32 = 0x14000;
const BELL: u32 = CTRL + (Ctl::NOTIFICATION.offset() + Notify::RESPONSE.offset()) as u32;
const CONSUMED: u32 = DESC + (Queue::COMMAND_OFFSET + Ring::CONSUMER_OFFSET) as u32;
const PUBLISHED: u32 = DESC + (Queue::RESPONSE_OFFSET + Ring::PRODUCER_OFFSET) as u32;
const PRODUCER: u32 = DESC + (Queue::COMMAND_OFFSET + Ring::PRODUCER_OFFSET) as u32;
const CONSUMER: u32 = DESC + (Queue::RESPONSE_OFFSET + Ring::CONSUMER_OFFSET) as u32;

#[derive(Default)]
struct Board {
    words: BTreeMap<u32, u32>,
    notifications: Vec<(u32, u32)>,
}

impl ManagementPort for Board {
    type Error = ();
    fn read(&mut self, address: u32) -> Result<u32, ()> {
        Ok(self.get(address))
    }
    fn write(&mut self, address: u32, data: u32) -> Result<(), ()> {
        if address == BELL {
            assert_eq!(data, 1);
            self.notifications
                .push((self.get(CONSUMED), self.get(PUBLISHED)));
        }
        self.set(address, data);
        Ok(())
    }
}

impl Board {
    fn get(&self, address: u32) -> u32 {
        self.words.get(&address).copied().unwrap_or_default()
    }
    fn set(&mut self, address: u32, value: u32) {
        self.words.insert(address, value);
    }
    fn start() -> (Self, Control) {
        Self::with_functions(1)
    }
    fn with_functions(functions: u32) -> (Self, Control) {
        let mut board = Self::default();
        board.set(CTRL + Config::BOOTSTRAP.offset() as u32, DESC);
        board.set(CTRL + Config::ENABLE.offset() as u32, 1);
        for (offset, base) in [
            (Queue::COMMAND_OFFSET, CMD),
            (Queue::RESPONSE_OFFSET, RESP),
            (Queue::EVENT_OFFSET, EVENT),
        ] {
            let state = DESC + offset as u32;
            board.set(state + Ring::BASE_OFFSET as u32, base);
            board.set(state + Ring::CAPACITY_OFFSET as u32, 2);
        }
        for i in 0..2 {
            let slot = CMD + i * Request::RECORD_SIZE as u32;
            board.set(slot + Request::ID_OFFSET as u32, 42 + i);
            board.set(slot + Request::ID_OFFSET as u32 + 4, 0x1234);
            board.set(
                slot + Request::OPCODE_OFFSET as u32,
                ControlRequestOpcode::AcquireChannel.raw(),
            );
        }
        board.set(PRODUCER, 2);
        (
            board,
            Control::new(REG, CTRL, DESC..END, 1, functions).unwrap(),
        )
    }
}
#[test]
fn coalesced_requests_publish_only_after_consumption_and_response_storage() {
    let (mut b, mut control) = Board::start();
    control.service(&mut b).unwrap();
    assert_eq!(b.notifications, [(1, 0), (1, 1), (2, 1), (2, 2)]);
    for (i, status) in [
        ControlResponseStatus::Success,
        ControlResponseStatus::NoResources,
    ]
    .iter()
    .enumerate()
    {
        let at = RESP + (i * Response::RECORD_SIZE) as u32;
        assert_eq!(b.get(at + Response::ID_OFFSET as u32), 42 + i as u32);
        assert_eq!(b.get(at + Response::ID_OFFSET as u32 + 4), 0x1234);
        assert_eq!(b.get(at + Response::STATUS_OFFSET as u32), status.raw());
    }
    assert_eq!(b.get(REG.windows), 1);
}
#[test]
fn space_doorbell_resumes_after_wrap_without_rebinding() {
    let (mut b, mut control) = Board::start();
    b.set(CONSUMED, u32::MAX);
    b.set(PRODUCER, 0);
    b.set(PUBLISHED, 2);
    control.service(&mut b).unwrap();
    assert!(b.notifications.is_empty());
    b.set(DESC + Queue::RESPONSE_OFFSET as u32, END);
    b.set(CONSUMER, 1);
    control.service(&mut b).unwrap();
    assert_eq!(b.notifications, [(0, 2), (0, 3)]);
    assert_eq!(b.get(RESP + Response::ID_OFFSET as u32), 43);
}
#[test]
fn malformed_geometry_and_bad_cursors_never_grant_or_notify() {
    for (addr, bad) in [
        (CTRL + Config::BOOTSTRAP.offset() as u32 + 4, 1),
        (DESC + Ring::CAPACITY_OFFSET as u32, 3),
        (DESC, END - 8),
        (DESC + Queue::RESPONSE_OFFSET as u32, CMD),
        (PRODUCER, 3),
        (CONSUMER, 1),
    ] {
        let (mut b, mut control) = Board::start();
        b.set(addr, bad);
        assert!(control.service(&mut b).is_err());
        assert_eq!(b.get(REG.windows), 0);
        assert!(b.notifications.is_empty());
    }
}
#[test]
fn disabled_and_unknown_control_requests_have_no_effect() {
    let (mut b, mut control) = Board::start();
    b.set(CTRL + Config::ENABLE.offset() as u32, 0);
    control.service(&mut b).unwrap();
    b.set(CTRL + Config::ENABLE.offset() as u32, 1);
    b.set(CMD + Request::OPCODE_OFFSET as u32, u32::MAX);
    assert_eq!(control.service(&mut b), Err(ControlError::Unsupported));
    assert!(b.notifications.is_empty());
}

#[test]
fn failed_response_does_not_publish_or_overwrite_the_peer_cursor() {
    struct FailDuringResponse(Board);
    impl ManagementPort for FailDuringResponse {
        type Error = ();
        fn read(&mut self, address: u32) -> Result<u32, ()> {
            self.0.read(address)
        }
        fn write(&mut self, address: u32, value: u32) -> Result<(), ()> {
            if address == RESP + Response::STATUS_OFFSET as u32 {
                return Err(());
            }
            self.0.write(address, value)
        }
    }

    let (board, mut control) = Board::start();
    let mut bus = FailDuringResponse(board);
    assert_eq!(control.service(&mut bus), Err(ControlError::Access));
    assert_eq!(bus.0.notifications, [(1, 0)]);
    assert_eq!(bus.0.get(PUBLISHED), 0);
    assert_eq!(bus.0.get(PRODUCER), 2);
}

#[test]
fn register_aperture_must_fit_before_use() {
    let end = u32::MAX - (Ctl::NOTIFICATION.offset() + Notify::RESPONSE.offset()) as u32 - 3;
    assert!(matches!(
        Control::new(REG, end, DESC..END, 1, 1),
        Err(ControlError::Geometry)
    ));
}
