//! Event transport failures are recoverable independently of DMA.
use super::*;

#[test]
fn event_failure_does_not_poison_management_or_allow_aliasing() {
    for (address, value) in [
        (STATE, CMD),
        (STATE, RESP),
        (STATE, DESC),
        (PUBLISHED_EVENT, 2),
        (STATE + Ring::CAPACITY_OFFSET as u32, 0),
    ] {
        let (mut p, mut c) = Port::fixture();
        p.board.set(address, value);
        p.request(&mut c, AcquireChannel, Success);
        assert_eq!(
            p.board.get(EVENT_ERROR),
            u32::from(EventRingErrorCode::InvalidRing.raw())
        );
        p.request(&mut c, ResetEvents, InvalidState);
        assert_eq!(p.events.len(), 1);
        p.board.set(
            address,
            if address == STATE {
                EVENT
            } else if address == PUBLISHED_EVENT {
                0
            } else {
                1
            },
        );
        p.request(&mut c, ResetEvents, Success);
    }
}
#[test]
fn a_partial_event_store_stops_publication_and_is_never_retried() {
    for address in [EVENT + ControlEvent::CODE_OFFSET as u32, PUBLISHED_EVENT] {
        let (mut p, mut c) = Port::fixture();
        p.fail_write = Some(address);
        p.fault();
        p.request(&mut c, ReleaseChannel, DeviceFailed);
        p.fail_write = None;
        c.service(&mut p).unwrap();
        assert_eq!(p.events.len(), 1);
        assert_eq!(p.board.get(PUBLISHED_EVENT), 0);
        assert_eq!(
            p.board.get(EVENT_ERROR),
            u32::from(EventRingErrorCode::AccessError.raw())
        );
    }
}

#[test]
fn invalid_peer_cursor_stops_the_event_producer_before_any_store() {
    let (mut p, mut c) = Port::fixture();
    p.request(&mut c, AcquireChannel, Success);
    p.board.set(STATE + Ring::CONSUMER_OFFSET as u32, 1);
    p.fail_write = Some(EVENT);
    p.fault();
    p.request(&mut c, ResetChannel, DeviceFailed);
    let invalid = u32::from(EventRingErrorCode::InvalidRing.raw());
    assert_eq!(p.events, [(0, invalid, 0)]);
    p.request(&mut c, ResetDma, Success);
    p.fault();
    p.request(&mut c, ReleaseChannel, DeviceFailed);
    assert_eq!(p.events, [(0, invalid, 0)]);
    assert_eq!(p.board.get(EVENT_ERROR), invalid);
}
