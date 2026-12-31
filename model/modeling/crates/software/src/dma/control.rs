use super::{
    Error,
    registers::{read_word, write},
};
use hw_model_io::register::RegisterAccess;
use pdma_model_contract::dma::{
    ChannelAdmin, ChannelBlock, ChannelFatalCode, ChannelFatalValues, ChannelId,
    ChannelIrqCauseValues, ChannelIrqMaskValues, DmaControl, DmaFatalCode, DmaFatalValues,
    DmaRegisters, FaultStatusValues, WorkSync,
};

/// Register control without DMA ring ownership or allocation.
#[derive(Debug)]
pub struct ChannelControl {
    pub(super) channel: usize,
    admin: usize,
    global: usize,
}

impl ChannelControl {
    /// Discovers a hardware channel through the supplied register capability.
    pub async fn discover<B: RegisterAccess + Sync>(
        bus: &B,
        id: ChannelId,
    ) -> Result<Self, Error<B::Error>> {
        Self::discover_at(bus, id, 0).await
    }

    /// Discovers a channel in a DMA block placed in the caller's register bus.
    /// The discovery word and each selected register block must fit the 32-bit bus.
    pub async fn discover_at<B: RegisterAccess + Sync>(
        bus: &B,
        id: ChannelId,
        dma_base: u32,
    ) -> Result<Self, Error<B::Error>> {
        let dma_base = usize::try_from(dma_base).map_err(|_| Error::Geometry)?;
        let address = |offset, extent: usize| -> Result<usize, Error<B::Error>> {
            let start = dma_base.checked_add(offset).ok_or(Error::Geometry)?;
            let last = extent
                .checked_sub(1)
                .and_then(|delta| start.checked_add(delta))
                .ok_or(Error::Geometry)?;
            u32::try_from(last).map_err(|_| Error::Geometry)?;
            Ok(start)
        };
        let capacity = DmaRegisters::hier().discovery().channel_num();
        let count_addr = address(capacity.offset(), capacity.definition().width())?;
        let available = read_word(bus, count_addr).await?;
        let count = usize::try_from(available).map_err(|_| Error::Geometry)?;
        if id.index() >= count {
            return Err(Error::Channel {
                requested: id,
                available,
            });
        }
        let layout = DmaRegisters::new(count).map_err(|_| Error::Geometry)?;
        let dma = layout.hier();
        let channel = dma.channels(id.index()).ok_or(Error::Geometry)?;
        let admin = dma.admin();
        let recovery = admin.channels(id.index()).ok_or(Error::Geometry)?;
        Ok(Self {
            channel: address(channel.offset(), ChannelBlock::EXTENT)?,
            admin: address(recovery.offset(), ChannelAdmin::EXTENT)?,
            global: address(admin.control().offset(), DmaControl::EXTENT)?,
        })
    }

    /// Read back prior Work writes on the owner's ordered MMIO path.
    /// Stop all submitters and interrupt handlers first. A different requester
    /// or an unordered bridge cannot provide this guarantee. DMA may still be busy.
    pub async fn sync_work_writes<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<(), Error<B::Error>> {
        let value = self
            .channel_read_word(bus, ChannelBlock::hier().control().work_sync().offset())
            .await?;
        if u64::from(value) != WorkSync::SPEC.reset_value() {
            return Err(Error::WorkSync(value));
        }
        Ok(())
    }

    /// Reports whether a payload fault is waiting for software repair and resume.
    pub async fn faulted<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<bool, Error<B::Error>> {
        let raw = self
            .channel_read_word(
                bus,
                ChannelBlock::hier()
                    .control()
                    .recovery()
                    .fault_status()
                    .offset(),
            )
            .await?;
        Ok(FaultStatusValues::new(raw).faulted())
    }

    /// Requests retry after platform mapping repair, serialized with reset and release.
    /// Does not enable the channel, clear errors, or acknowledge task completion.
    pub async fn resume<B: RegisterAccess + Sync>(&self, bus: &B) -> Result<(), Error<B::Error>> {
        self.channel_write(
            bus,
            ChannelBlock::hier().control().recovery().resume().offset(),
            &1_u32.to_le_bytes(),
        )
        .await
    }

    /// Reads the hardware's sticky channel fatal code.
    pub async fn fatal<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<ChannelFatalCode, Error<B::Error>> {
        let raw = self
            .channel_read_word(
                bus,
                ChannelBlock::hier().control().recovery().fatal().offset(),
            )
            .await?;
        ChannelFatalValues::new(raw)
            .code()
            .map_err(Error::RegisterCodec)
    }

    /// Enables or masks all channel interrupt notifications.
    ///
    /// Enabling asserts IRQ immediately for any active, unmasked cause.
    pub async fn set_irq_enabled<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
        enabled: bool,
    ) -> Result<(), Error<B::Error>> {
        self.channel_write(
            bus,
            ChannelBlock::hier().control().irq().enable().offset(),
            &u32::from(enabled).to_le_bytes(),
        )
        .await
    }

    /// Masks event-nonempty and Trap notifications; errors and fatals bypass this mask.
    ///
    /// Clearing a mask exposes an active cause immediately when IRQ is enabled.
    pub async fn set_irq_mask<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
        mask: ChannelIrqMaskValues,
    ) -> Result<(), Error<B::Error>> {
        self.channel_write(
            bus,
            ChannelBlock::hier().control().irq().mask().offset(),
            &mask.raw().to_le_bytes(),
        )
        .await
    }

    /// Reads channel causes regardless of interrupt masks without acknowledging them.
    pub async fn irq_cause<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<ChannelIrqCauseValues, Error<B::Error>> {
        self.channel_read_word(bus, ChannelBlock::hier().control().irq().cause().offset())
            .await
            .map(ChannelIrqCauseValues::new)
    }

    /// Acknowledges Trap without retracting a platform-pending notification.
    pub async fn acknowledge_trap<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<(), Error<B::Error>> {
        self.channel_write(
            bus,
            ChannelBlock::hier().control().irq().trap_ack().offset(),
            &1_u32.to_le_bytes(),
        )
        .await
    }

    /// Requests channel reset and waits for disabled, unconfigured hardware.
    ///
    /// Success means all prior command, list, payload and event memory accesses have
    /// drained and no later access can belong to that work. External memory is preserved;
    /// construct a fresh ring driver before reuse. Hardware must run independently.
    ///
    /// # Cancel safety
    /// Dropping this future, including through a caller timeout, does not cancel an accepted
    /// hardware request. A timeout is not completion: keep its memory valid until reset reads zero.
    pub async fn reset<B: RegisterAccess + Sync>(&self, bus: &B) -> Result<(), Error<B::Error>> {
        self.request_reset(bus).await?;
        self.wait_reset(bus).await
    }

    /// Requests reset without claiming that accepted hardware work has drained.
    pub async fn request_reset<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<(), Error<B::Error>> {
        write(
            bus,
            self.admin + ChannelAdmin::RESET.offset(),
            &1_u32.to_le_bytes(),
        )
        .await
    }

    /// Waits for hardware cleanup; cancellation leaves its request and memory obligations intact.
    pub async fn wait_reset<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<(), Error<B::Error>> {
        while self.reset_in_progress(bus).await? {
            tokio::task::yield_now().await;
        }
        Ok(())
    }

    /// Samples hardware reset busy without waiting or changing its request.
    pub async fn reset_in_progress<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<bool, Error<B::Error>> {
        read_word(bus, self.admin + ChannelAdmin::RESET.offset())
            .await
            .map(|busy| busy != 0)
    }

    /// Reads the sticky device-wide fatal, which channel reset cannot clear.
    pub async fn dma_fatal<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<DmaFatalCode, Error<B::Error>> {
        let raw = read_word(bus, self.global + DmaControl::FATAL.offset()).await?;
        DmaFatalValues::new(raw)
            .code()
            .map_err(Error::RegisterCodec)
    }

    /// Enables or masks device-fatal notifications independently of the channel gate.
    ///
    /// Enabling asserts the device IRQ if device fatal is active.
    pub async fn set_dma_irq_enabled<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
        enabled: bool,
    ) -> Result<(), Error<B::Error>> {
        write(
            bus,
            self.global + DmaControl::IRQ_ENABLE.offset(),
            &u32::from(enabled).to_le_bytes(),
        )
        .await
    }

    /// Requests device reset and waits for every channel to become disabled and unconfigured.
    ///
    /// Success drains all prior command, list, payload and event memory accesses across
    /// all channels and prevents later accesses by that work. External memory is preserved;
    /// construct fresh drivers before reuse. Hardware must run independently.
    ///
    /// # Cancel safety
    /// Dropping this future, including through a caller timeout, leaves an accepted request
    /// owned by hardware. Keep all affected memory valid until device reset reads zero.
    /// A timeout never indicates successful reset completion.
    pub async fn reset_dma<B: RegisterAccess + Sync>(
        &self,
        bus: &B,
    ) -> Result<(), Error<B::Error>> {
        write(
            bus,
            self.global + DmaControl::RESET.offset(),
            &1_u32.to_le_bytes(),
        )
        .await?;
        while read_word(bus, self.global + DmaControl::RESET.offset()).await? != 0 {
            tokio::task::yield_now().await;
        }
        Ok(())
    }
}
