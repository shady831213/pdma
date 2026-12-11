use hw_model_schema::{RegisterAccessError, RegisterWindow};
use pdma_model_contract::hw_components::firmware::FirmwareRegisters;

/// Firmware-owned boot and work-port controls. Host can observe the boot report.
#[derive(Debug)]
pub struct FirmwareStatus {
    registers: RegisterWindow<FirmwareRegisters>,
}

impl FirmwareStatus {
    /// Creates a Booting report with no error at the supplied base.
    pub const fn new(base: usize) -> Self {
        Self {
            registers: RegisterWindow::new(base),
        }
    }

    /// Clears a previous report during subsystem reset, not DMA/channel reset.
    pub const fn reset(&mut self) {
        self.registers = RegisterWindow::new(self.registers.base());
    }

    /// Core-clock write permission input of the managed DMA instance.
    pub fn admin_work_write_enable(&self) -> bool {
        self.registers.values.work_write_enable.enabled()
    }

    /// Host can observe boot, but cannot inspect the privileged write-enable register.
    pub fn host_read(&mut self, address: usize, out: &mut [u8]) -> Result<(), RegisterAccessError> {
        if let Some(offset) = address.checked_sub(self.registers.base())
            && (FirmwareRegisters::WORK_WRITE_ENABLE.offset()..FirmwareRegisters::EXTENT)
                .contains(&offset)
        {
            return Err(RegisterAccessError::ReadForbidden { offset });
        }
        self.registers.read(address, out)
    }

    /// Reads the privileged firmware aperture.
    pub fn management_read(
        &mut self,
        address: usize,
        out: &mut [u8],
    ) -> Result<(), RegisterAccessError> {
        self.registers.read(address, out)
    }

    /// Writes a firmware-owned register through its privileged bus.
    pub fn management_write(
        &mut self,
        address: usize,
        bytes: &[u8],
    ) -> Result<(), RegisterAccessError> {
        self.registers.write(address, bytes)
    }

    /// Rejects Host writes without allowing them to change firmware state.
    pub fn host_write(&self, address: usize, _: &[u8]) -> Result<(), RegisterAccessError> {
        let offset = address
            .checked_sub(self.registers.base())
            .filter(|offset| *offset < FirmwareRegisters::EXTENT)
            .ok_or(RegisterAccessError::OutsideWindow { address })?;
        Err(RegisterAccessError::WriteForbidden { offset })
    }
}
