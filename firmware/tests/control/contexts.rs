use super::*;
use ControlRequestOpcode::{
    AbortContext, AcquireChannel, CreateContext, DestroyContext, DrainContext,
};
use ControlResponseStatus::*;
use pdma_model_contract::hw_components::context::{
    ContextEntryRegisters as Entry, ContextManagementRegisters as Admin,
    ContextResultState as State, ContextTableRegisters as Table,
};
use pdma_model_contract::memory::{ContextAttributes, ContextAttributesAddressSpace as Mode};

const TABLE: u32 = 0x4000;
const RESULT: u32 = TABLE + Admin::RESULT.offset() as u32;
const ACTION: u32 = TABLE + Admin::REQUEST.offset() as u32;

fn entry() -> u32 {
    TABLE
        + Table::for_channels(1, 1)
            .unwrap()
            .entries()
            .offset(0)
            .unwrap() as u32
}

fn submit(
    board: &mut Board,
    control: &mut Control,
    opcode: ControlRequestOpcode,
    function: u32,
    context: u32,
    (mode, pasid): (Mode, u32),
    expected: ControlResponseStatus,
) -> u32 {
    let head = board.get(PUBLISHED);
    let slot = head % 2;
    let request = CMD + slot * Request::RECORD_SIZE as u32;
    let attributes = request + Request::ATTRIBUTES_OFFSET as u32;
    board.set(
        attributes + ContextAttributes::ADDRESS_SPACE_OFFSET as u32,
        mode.raw(),
    );
    board.set(attributes + ContextAttributes::PASID_OFFSET as u32, pasid);
    board.set(request + Request::OPCODE_OFFSET as u32, opcode.raw());
    board.set(request + Request::FUNCTION_OFFSET as u32, function);
    board.set(request + Request::CONTEXT_OFFSET as u32, context);
    board.set(CONSUMER, head);
    board.set(PRODUCER, head + 1);
    control.service(board).unwrap();
    assert_eq!(board.get(PUBLISHED), head + 1);
    let response = RESP + slot * Response::RECORD_SIZE as u32;
    assert_eq!(
        board.get(response + Response::STATUS_OFFSET as u32),
        expected.raw()
    );
    response
}

#[test]
fn creation_checks_attributes_capacity_and_full_selector_before_maintenance() {
    let (mut b, mut c) = Board::with_functions(2);
    b.set(TABLE + Admin::CAPACITY.offset() as u32, 1);
    submit(
        &mut b,
        &mut c,
        CreateContext,
        1,
        0,
        (Mode::Default, 1),
        InvalidAttributes,
    );
    submit(
        &mut b,
        &mut c,
        CreateContext,
        1,
        0,
        (Mode::Pasid, 1 << 20),
        InvalidAttributes,
    );
    let r = submit(
        &mut b,
        &mut c,
        CreateContext,
        1,
        u32::MAX,
        (Mode::Pasid, 0),
        Success,
    );
    assert_eq!(b.get(r + Response::CONTEXT_OFFSET as u32), 0);
    assert_eq!(b.get(entry() + Entry::OWNER.offset() as u32), 1);
    assert_eq!(b.get(entry() + Entry::VALID.offset() as u32), 1);
    submit(
        &mut b,
        &mut c,
        CreateContext,
        0,
        0,
        (Mode::Default, 0),
        NoResources,
    );
    submit(
        &mut b,
        &mut c,
        DestroyContext,
        0,
        0,
        (Mode::Default, 0),
        PermissionDenied,
    );
    submit(
        &mut b,
        &mut c,
        DestroyContext,
        1,
        1 << 30,
        (Mode::Default, 0),
        InvalidContext,
    );
    assert!(!b.words.contains_key(&ACTION));
}

#[test]
fn busy_and_failure_keep_binding_and_only_successful_destroy_recycles() {
    let (mut b, mut c) = Board::with_functions(2);
    b.set(TABLE + Admin::CAPACITY.offset() as u32, 1);
    let mut send =
        |board: &mut Board, op, status| submit(board, &mut c, op, 1, 0, (Mode::Default, 0), status);
    send(&mut b, AcquireChannel, Success);
    send(&mut b, CreateContext, Success);
    b.set(RESULT, State::Busy.raw() as u32);
    send(&mut b, DestroyContext, ContextBusy);
    b.set(RESULT, State::Failed.raw() as u32);
    b.set(
        TABLE
            + Table::for_channels(1, 1)
                .unwrap()
                .failed()
                .offset(0)
                .unwrap() as u32,
        1,
    );
    let r = send(&mut b, DestroyContext, MaintenanceFailed);
    assert_eq!(b.get(r + Response::CHANNEL_OFFSET as u32), 0);
    b.set(RESULT, State::Success.raw() as u32);
    send(&mut b, DrainContext, Success);
    send(&mut b, AbortContext, Success);
    assert_eq!(b.get(entry() + Entry::VALID.offset() as u32), 1);
    send(&mut b, DestroyContext, Success);
    assert_eq!(b.get(entry() + Entry::VALID.offset() as u32), 0);
    send(&mut b, DestroyContext, InvalidContext);
    submit(
        &mut b,
        &mut c,
        CreateContext,
        0,
        0,
        (Mode::Default, 0),
        Success,
    );
    assert_eq!(b.get(entry() + Entry::OWNER.offset() as u32), 0);
}
