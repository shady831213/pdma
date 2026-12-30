//! Firmware publishes a binding last and never invalidates it on a failed drain.
//! The hardware table is the source of truth, including after a DMA-only reset.
use super::{Control, ControlError, read, write};
use crate::{
    ManagementPort,
    layout::{
        ContextAttributeRegisters as Attributes, ContextAttributesAddressSpace as Space,
        ContextEntryRegisters as Entry, ContextManagementRegisters as Admin, ContextRequest,
        ContextRequestAction as Action, ContextResult, ContextResultState as State,
        ContextTableRegisters as Table, ControlRequest, ControlRequestOpcode as Op,
        ControlResponse, ControlResponseStatus as Status, Switch,
    },
};

impl Control {
    pub(super) fn manage_context(
        &mut self,
        port: &mut impl ManagementPort,
        req: ControlRequest,
        rsp: &mut ControlResponse,
    ) -> Result<Status, ControlError> {
        let base = self.registers.contexts;
        let admin = base + Table::MANAGEMENT_OFFSET;
        let count = read(port, admin + Admin::CAPACITY_OFFSET)?;
        // The tail bank contains one word for up to MAX_CHANNELS channels.
        if count == 0 {
            return Ok(if req.opcode == Op::CREATE_CONTEXT {
                Status::NO_RESOURCES
            } else {
                Status::INVALID_CONTEXT
            });
        }
        let bitmap = u32::try_from(Table::failed_offset(count) + u64::from(base))
            .map_err(|_| ControlError::Geometry)?;
        bitmap
            .checked_add(Table::FAILED_STRIDE - 1)
            .ok_or(ControlError::Geometry)?;
        let entry = |i: u32| base + Table::ENTRIES_OFFSET + i * Table::ENTRIES_STRIDE;
        if req.opcode == Op::CREATE_CONTEXT {
            let attr = req.attributes;
            if !matches!(
                (attr.address_space, attr.pasid),
                (Space::DEFAULT, 0) | (Space::PASID, 0..=0xf_ffff)
            ) {
                return Ok(Status::INVALID_ATTRIBUTES);
            }
            for i in 0..count {
                let at = entry(i);
                if Switch(read(port, at + Entry::VALID_OFFSET)?).enabled() {
                    continue;
                }
                write(port, at + Entry::OWNER_OFFSET, req.function)?;
                let config = at + Entry::ATTRIBUTES_OFFSET;
                write(
                    port,
                    config + Attributes::ADDRESS_SPACE_OFFSET,
                    attr.address_space.0,
                )?;
                write(port, config + Attributes::PASID_OFFSET, attr.pasid)?;
                self.observe(port)?;
                if self.failed() {
                    return Ok(Status::DEVICE_FAILED);
                }
                write(
                    port,
                    at + Entry::VALID_OFFSET,
                    Switch::default().with_enabled(true).0,
                )?;
                rsp.context = i;
                return Ok(Status::SUCCESS);
            }
            return Ok(Status::NO_RESOURCES);
        }
        if req.context >= count {
            return Ok(Status::INVALID_CONTEXT);
        }
        let at = entry(req.context);
        if !Switch(read(port, at + Entry::VALID_OFFSET)?).enabled() {
            return Ok(Status::INVALID_CONTEXT);
        }
        if read(port, at + Entry::OWNER_OFFSET)? != req.function {
            return Ok(Status::PERMISSION_DENIED);
        }
        let action = if req.opcode == Op::ABORT_CONTEXT {
            Action::ABORT
        } else {
            Action::DRAIN
        };
        let request = ContextRequest::default()
            .with_context_id(req.context)
            .with_action(action);
        let command = admin + Admin::REQUEST_OFFSET;
        write(port, command, request.0)?;
        loop {
            let state = ContextResult(read(port, admin + Admin::RESULT_OFFSET)?).state();
            self.observe(port)?;
            if self.failed() {
                return Ok(Status::DEVICE_FAILED);
            }
            return Ok(match state {
                State::PENDING => continue,
                State::SUCCESS => {
                    if req.opcode == Op::DESTROY_CONTEXT {
                        write(port, at + Entry::VALID_OFFSET, Switch::default().0)?;
                    }
                    Status::SUCCESS
                }
                State::INVALID_CONTEXT => Status::INVALID_CONTEXT,
                State::BUSY => Status::CONTEXT_BUSY,
                _ => {
                    let bits = read(port, bitmap)?;
                    rsp.channel = (0..self.count)
                        .find(|&i| {
                            self.owners[i as usize] == Some(req.function) && bits & (1 << i) != 0
                        })
                        .unwrap_or(u32::MAX);
                    Status::MAINTENANCE_FAILED
                }
            });
        }
    }
}
