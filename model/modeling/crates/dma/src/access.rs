use super::{Channel, Dma, Error};
use hw_model_schema::{RegisterAccessError, RegisterMapLayout, register_dispatch};
use pdma_model_contract::dma::{
    ChannelBlock, ChannelId, DmaControl, DmaDiscovery, DmaRegisters, ResetValues,
};

/// The two independent register views of a managed DMA core.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RegisterPort {
    /// Discovery and channel work. Function grant checks precede this port.
    Work,
    /// Discovery, administration and channel diagnostics with gated work writes.
    Admin,
}

impl<M, S> Dma<M, S> {
    /// Reads a register and applies the owning channel's immediate side effects.
    pub fn read(&mut self, offset: usize, destination: &mut [u8]) -> Result<(), Error> {
        register_dispatch!(
            self.discovery
                .read(offset, destination)
                .map_err(RegisterAccessError::widen),
            self.control
                .read(offset, destination)
                .map_err(RegisterAccessError::widen),
            self.read_channels(offset, destination),
            self.read_admin(offset, destination),
        )
        .map_err(Error::from)
    }

    /// Writes a register and applies the owning channel's immediate side effects.
    pub fn write(&mut self, offset: usize, source: &[u8]) -> Result<(), Error> {
        let result = register_dispatch!(
            self.discovery
                .write(offset, source)
                .map_err(RegisterAccessError::widen),
            self.write_control(offset, source),
            self.write_channels(offset, source),
            self.write_admin(offset, source),
        )
        .map_err(Error::from);
        if result.is_ok() {
            let id = self
                .layout
                .channels()
                .locate(offset)
                .map(|(index, _)| pdma_model_contract::dma::ChannelId::new(index));
            if let Some(id) = id {
                self.observe_channel(id);
            }
        }
        result
    }

    /// Reads through a managed port. The ordinary direct port uses [`Self::read`].
    pub fn read_port(
        &mut self,
        port: RegisterPort,
        offset: usize,
        bytes: &mut [u8],
    ) -> Result<(), Error> {
        self.check_port(port, offset, bytes.len())?;
        if port == RegisterPort::Admin
            && let Some((index, local)) = self.layout.channels().locate(offset)
        {
            return self
                .channels
                .get_mut(index)
                .ok_or(Error::Unmapped)?
                .peek(local, bytes)
                .map_err(Error::from);
        }
        self.read(offset, bytes)
    }

    /// Writes through a managed port to the same register owners as [`Self::write`].
    pub fn write_port(
        &mut self,
        port: RegisterPort,
        admin_work_write_enable: bool,
        offset: usize,
        bytes: &[u8],
    ) -> Result<(), Error> {
        self.check_port(port, offset, bytes.len())?;
        if port == RegisterPort::Admin
            && !admin_work_write_enable
            && let Some((_, local)) = self.layout.channels().locate(offset)
        {
            return Err(if ChannelBlock::register_definition(local).is_some() {
                Error::Access
            } else {
                Error::Unmapped
            });
        }
        self.write(offset, bytes)
    }

    fn check_port(&self, port: RegisterPort, offset: usize, width: usize) -> Result<(), Error> {
        let end = offset
            .checked_add(width)
            .filter(|_| width != 0)
            .ok_or(Error::Unmapped)?;
        let start = DmaRegisters::DISCOVERY.offset();
        let work = self.layout.channels();
        let admin = self.layout.admin();
        if (offset >= start && end <= start + DmaDiscovery::EXTENT)
            || (port == RegisterPort::Admin && offset >= admin.base() && end <= admin.end())
            || (offset >= work.base() && end <= work.end())
        {
            Ok(())
        } else {
            Err(Error::Unmapped)
        }
    }

    pub(super) fn write_control(
        &mut self,
        address: usize,
        source: &[u8],
    ) -> Result<(), RegisterAccessError<Error>> {
        let resetting = self.resetting();
        let mut requested = false;
        self.control.write_with(
            address,
            source,
            |offset, _, _| {
                if resetting && offset != DmaControl::RESET.offset() {
                    return Err(Error::ResetInProgress);
                }
                Ok(())
            },
            |offset, next| {
                if offset == DmaControl::RESET.offset() {
                    requested = next.reset.request();
                    next.reset = ResetValues::new(u32::from(resetting));
                }
            },
        )?;
        if requested {
            self.request_reset();
        }
        Ok(())
    }

    pub(super) fn read_channels(
        &mut self,
        address: usize,
        destination: &mut [u8],
    ) -> Result<(), RegisterAccessError<Error>> {
        let (channel, offset, _) = self.locate_channel(address)?;
        register_dispatch!(
            channel.read(offset, destination),
            Err(RegisterAccessError::InvalidOffset { offset }),
        )
    }

    pub(super) fn write_channels(
        &mut self,
        address: usize,
        source: &[u8],
    ) -> Result<(), RegisterAccessError<Error>> {
        let halted = self.halted();
        let resetting = self.resetting();
        let (channel, offset, maintenance) = self.locate_channel(address)?;
        if resetting {
            return Err(RegisterAccessError::Other(Error::ResetInProgress));
        }
        if halted {
            return Err(RegisterAccessError::Other(Error::Halted));
        }
        register_dispatch!(
            channel.write(offset, source, maintenance),
            Err(RegisterAccessError::InvalidOffset { offset }),
        )
    }

    pub(super) fn read_admin(
        &mut self,
        address: usize,
        destination: &mut [u8],
    ) -> Result<(), RegisterAccessError<Error>> {
        let (channel, offset) = self.locate_admin(address)?;
        channel
            .admin
            .read(offset, destination)
            .map_err(RegisterAccessError::widen)
    }

    pub(super) fn write_admin(
        &mut self,
        address: usize,
        source: &[u8],
    ) -> Result<(), RegisterAccessError<Error>> {
        let (channel, offset) = self.locate_admin(address)?;
        channel.write_admin(offset, source)?;
        self.release_invalid_grant();
        self.refresh_maintenance();
        Ok(())
    }

    fn locate_channel(
        &mut self,
        address: usize,
    ) -> Result<(&mut Channel, usize, bool), RegisterAccessError<Error>> {
        let (index, offset) = self
            .layout
            .channels()
            .locate(address)
            .ok_or(RegisterAccessError::OutsideWindow { address })?;
        let maintenance = self
            .maintenance_interlock(Some(ChannelId::new(index)))
            .is_err();
        let channel = self
            .channels
            .get_mut(index)
            .ok_or(RegisterAccessError::OutsideWindow { address })?;
        Ok((channel, offset, maintenance))
    }

    fn locate_admin(
        &mut self,
        address: usize,
    ) -> Result<(&mut Channel, usize), RegisterAccessError<Error>> {
        let admin = self.layout.admin();
        let (index, offset) = admin
            .locate(address)
            .and_then(|(_, offset)| admin.child().channels().locate(offset))
            .ok_or(RegisterAccessError::OutsideWindow { address })?;
        let channel = self
            .channels
            .get_mut(index)
            .ok_or(RegisterAccessError::OutsideWindow { address })?;
        Ok((channel, offset))
    }
}
