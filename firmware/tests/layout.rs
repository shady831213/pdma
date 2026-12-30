//! Compare the bare-metal word interface against the model's independent byte codec.
use pdma_firmware::layout as fw;
use pdma_model_contract::{
    control as model,
    hw_components::firmware::{FirmwareBootError, FirmwareBootState, FirmwareBootValues},
    memory::{ContextAttributes, ContextAttributesAddressSpace},
};

#[test]
fn channel_reset_address_tracks_the_admin_bank_for_every_population() {
    use pdma_model_contract::dma::{ChannelAdmin, ChannelId};
    let registers = pdma_firmware::Registers {
        dma: 0x4000,
        windows: 0x8000,
        contexts: 0xa000,
        firmware: 0x9000,
    };
    for count in 1..=pdma_firmware::MAX_CHANNELS {
        for index in 0..count {
            let base = ChannelId::new(index as usize)
                .admin_offset(count as usize)
                .unwrap();
            let offset = u32::try_from(base + ChannelAdmin::RESET.offset()).unwrap();
            assert_eq!(registers.channel_reset(index), Some(registers.dma + offset));
        }
    }
    assert_eq!(registers.channel_reset(u32::MAX), None);
}

fn words<const N: usize>(bytes: &[u8]) -> [u32; N] {
    let mut result = [0; N];
    assert_eq!(bytes.len(), size_of_val(&result));
    for (word, bytes) in result.iter_mut().zip(bytes.as_chunks::<4>().0) {
        *word = u32::from_le_bytes(*bytes);
    }
    result
}

#[test]
fn request_preserves_nested_attributes_and_unknown_opcodes() {
    let request = model::ControlRequest {
        id: 0x1_2345_6789,
        opcode: model::ControlRequestOpcode::CreateContext,
        function: 7,
        channel: 5,
        context: 4,
        attributes: ContextAttributes {
            address_space: ContextAttributesAddressSpace::Pasid,
            pasid: 123,
        },
    };
    let encoded = words(&request.to_bytes().unwrap());
    let mut decoded = fw::ControlRequest::from_words(encoded);
    assert_eq!(decoded.opcode, fw::ControlRequestOpcode::CREATE_CONTEXT);
    assert_eq!(
        decoded.attributes.address_space,
        fw::ContextAttributesAddressSpace::PASID
    );
    assert_eq!(decoded.attributes.pasid, request.attributes.pasid);
    assert_eq!(decoded.id, request.id);
    assert_eq!(decoded.into_words(), encoded);
    decoded.opcode = fw::ControlRequestOpcode(u32::MAX);
    assert_eq!(
        fw::ControlRequest::from_words(decoded.into_words()),
        decoded
    );
}

#[test]
fn response_includes_zeroed_tail_padding() {
    let response = model::ControlResponse {
        id: 0xabcd_1234_0102_0304,
        status: model::ControlResponseStatus::InvalidFunction,
        channel: 3,
        context: 11,
    };
    let value = fw::ControlResponse {
        status: fw::ControlResponseStatus::INVALID_FUNCTION,
        id: response.id,
        channel: response.channel,
        context: response.context,
    };
    assert_eq!(value.into_words(), words(&response.to_bytes().unwrap()));
}

#[test]
fn register_updates_preserve_other_fields() {
    let expected = FirmwareBootValues::default()
        .with_state(FirmwareBootState::Failed)
        .with_error(FirmwareBootError::WindowSetup);
    let boot = fw::FirmwareBoot::default()
        .with_error(fw::FirmwareBootError::WINDOW_SETUP)
        .with_state(fw::FirmwareBootState::FAILED);
    assert_eq!(boot.0, expected.raw());
    assert_eq!(boot.state(), fw::FirmwareBootState::FAILED);
    assert_eq!(boot.error(), fw::FirmwareBootError::WINDOW_SETUP);
}

#[test]
fn nested_queue_preserves_independent_cursors_and_addresses() {
    let ring = |index: u32| model::ControlRingState {
        base: (u64::from(index) << 32) | 0x8000,
        capacity: 1 << index,
        producer: index,
        consumer: index - 1,
    };
    let descriptor = model::ControlQueue {
        command: ring(1),
        response: ring(2),
        event: ring(3),
    };
    let encoded = words(&descriptor.to_bytes().unwrap());
    let decoded = fw::ControlQueue::from_words(encoded);
    assert_eq!(decoded.command.base, descriptor.command.base);
    assert_eq!(decoded.response.capacity, descriptor.response.capacity);
    assert_eq!(decoded.event.consumer, descriptor.event.consumer);
    assert_eq!(decoded.into_words(), encoded);
}

#[test]
fn context_entry_and_tail_addresses_follow_the_selected_population() {
    use pdma_model_contract::hw_components::context::ContextTableRegisters;
    for capacity in [1u32, 2, 3, 12, 255] {
        let map = ContextTableRegisters::for_channels(capacity as usize, 8).unwrap();
        for i in 0..capacity {
            let offset = fw::ContextTableRegisters::ENTRIES_OFFSET
                + i * fw::ContextTableRegisters::ENTRIES_STRIDE;
            assert_eq!(map.entries().offset(i as usize), Some(offset as usize));
        }
        assert_eq!(
            fw::ContextTableRegisters::failed_offset(capacity),
            map.failed().base() as u64
        );
    }
}
