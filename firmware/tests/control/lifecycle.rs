use super::*;
use ControlRequestOpcode::{ReleaseChannel, ResetChannel};
use ControlResponseStatus::{InvalidChannel, InvalidFunction, NotAllocated, Success};
use pdma_model_contract::dma::{ChannelAdmin, ChannelId};

/// A deliberately slow DMA. The only completion witness is a successful
/// Admin read of zero. The first response slot belongs to the prior grant.
struct Draining {
    board: Board,
    reset: u32,
    busy: Option<u8>,
    fail_read: bool,
}

impl ManagementPort for Draining {
    type Error = ();
    fn read(&mut self, address: u32) -> Result<u32, ()> {
        if address != self.reset {
            return self.board.read(address);
        }
        assert_eq!(self.board.get(REG.windows), 0);
        assert_eq!(self.board.get(PUBLISHED), 1);
        if self.fail_read {
            return Err(());
        }
        let remaining = self.busy.expect("unexpected reset poll");
        self.busy = remaining.checked_sub(1);
        Ok(u32::from(remaining != 0))
    }

    fn write(&mut self, address: u32, data: u32) -> Result<(), ()> {
        if address == self.reset {
            assert_eq!(self.board.get(REG.windows), 0);
            assert_eq!(data, 1);
            assert!(self.busy.replace(3).is_none());
        } else if self.busy.is_some() {
            panic!("firmware wrote {address:#x} while DMA still busy");
        }
        self.board.write(address, data)
    }
}

fn after_grant(op: ControlRequestOpcode) -> (Draining, Control) {
    let (mut board, mut control) = Board::start();
    board.set(
        CMD + (Request::RECORD_SIZE + Request::OPCODE_OFFSET) as u32,
        op.raw(),
    );
    board.set(PRODUCER, 1);
    control.service(&mut board).unwrap();
    assert_eq!(board.get(REG.windows), 1);
    board.set(CONSUMER, 1);
    board.set(PRODUCER, 2);
    let offset = ChannelId::new(0).admin_offset(1).unwrap() + ChannelAdmin::RESET.offset();
    (
        Draining {
            board,
            reset: REG.dma + offset as u32,
            busy: None,
            fail_read: false,
        },
        control,
    )
}

#[test]
fn reset_reopens_but_release_frees_only_after_draining() {
    for (op, open) in [(ResetChannel, 1), (ReleaseChannel, 0)] {
        let (mut port, mut control) = after_grant(op);
        control.service(&mut port).unwrap();
        assert_eq!(port.board.get(PUBLISHED), 2);
        assert_eq!(port.board.get(REG.windows), open);
        assert_eq!(
            port.board
                .get(RESP + (Response::RECORD_SIZE + Response::STATUS_OFFSET) as u32),
            Success.raw()
        );
        port.board.set(CONSUMER, 2);
        port.board.set(PRODUCER, 3);
        control.service(&mut port).unwrap();
        let status = if open == 0 {
            Success
        } else {
            ControlResponseStatus::NoResources
        };
        assert_eq!(
            port.board.get(RESP + Response::STATUS_OFFSET as u32),
            status.raw()
        );
        assert_eq!(port.board.get(REG.windows), 1);
    }
}

#[test]
fn failed_reset_observation_keeps_the_window_closed_and_the_response_unpublished() {
    let (mut port, mut control) = after_grant(ResetChannel);
    port.fail_read = true;
    assert_eq!(control.service(&mut port), Err(ControlError::Access));
    assert_eq!(port.board.get(REG.windows), 0);
    assert_eq!(port.board.get(PUBLISHED), 1);
}

#[test]
fn invalid_lifecycle_requests_do_not_touch_hardware_or_block_the_next_grant() {
    for (op, function, channel, status) in [
        (ReleaseChannel, 0, 0, NotAllocated),
        (ResetChannel, 0, 1, InvalidChannel),
        (ResetChannel, 1, 0, InvalidFunction),
    ] {
        let (mut board, mut control) = Board::start();
        board.set(CMD + Request::OPCODE_OFFSET as u32, op.raw());
        board.set(CMD + Request::FUNCTION_OFFSET as u32, function);
        board.set(CMD + Request::CHANNEL_OFFSET as u32, channel);
        control.service(&mut board).unwrap();
        assert_eq!(
            board.get(RESP + Response::STATUS_OFFSET as u32),
            status.raw()
        );
        assert_eq!(
            board.get(RESP + (Response::RECORD_SIZE + Response::STATUS_OFFSET) as u32),
            Success.raw()
        );
        assert_eq!(board.get(REG.windows), 1);
    }
}
