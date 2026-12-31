//! MMIO discovery and placement boundaries without allocating a channel array.

use hw_model_io::register::RegisterAccess;
use pdma_model_contract::dma::{ChannelBlock, ChannelId};
use pdma_model_software::dma::{ChannelControl, Error};
use std::sync::Mutex;

struct Probe {
    count: u32,
    accesses: Mutex<Vec<(u32, Option<u32>)>>,
}

impl Probe {
    const fn new(count: u32) -> Self {
        Self {
            count,
            accesses: Mutex::new(Vec::new()),
        }
    }
}

impl RegisterAccess for Probe {
    type Error = pdma_model_dma::Error;

    async fn read(&self, offset: u32, bytes: &mut [u8]) -> Result<(), Self::Error> {
        self.accesses
            .lock()
            .map_err(|_| Self::Error::Unmapped)?
            .push((offset, None));
        bytes.copy_from_slice(&self.count.to_le_bytes());
        Ok(())
    }

    async fn write(&self, offset: u32, bytes: &[u8]) -> Result<(), Self::Error> {
        let value = u32::from_le_bytes(bytes.try_into().map_err(|_| Self::Error::Access)?);
        self.accesses
            .lock()
            .map_err(|_| Self::Error::Unmapped)?
            .push((offset, Some(value)));
        Ok(())
    }
}

#[tokio::test]
async fn discovery_places_the_last_channel_across_an_admin_page_boundary()
-> Result<(), Box<dyn std::error::Error>> {
    // Given the populations immediately before and after administration outgrows one page.
    let base = 0x4000;
    for (count, data) in [(1019, 4096), (1020, 8192)] {
        let bus = Probe::new(count);
        let last = count - 1;
        // When software discovers and controls the last channel of the relocated device.
        let id = ChannelId::new(usize::try_from(last)?);
        let control = ChannelControl::discover_at(&bus, id, base).await?;
        control.set_irq_enabled(&bus, true).await?;
        control.request_reset(&bus).await?;
        control.set_dma_irq_enabled(&bus, true).await?;
        // Then only the data bank shifts a page. Discovery reads just the count.
        assert_eq!(
            bus.accesses.into_inner().unwrap(),
            [
                (base, None),
                (base + data + last * 4096 + 64, Some(1)),
                (base + 20 + last * 4, Some(1)),
                (base + 8, Some(1)),
            ]
        );
    }
    Ok(())
}

#[tokio::test]
async fn discovery_checks_the_whole_count_word_before_reading() {
    // Given the final complete word of a 32-bit bus and the next byte.
    let last = u32::MAX - 3;
    let id = ChannelId::new(0);
    // When the count word fits, a zero count rejects the channel before binding.
    let empty = Probe::new(0);
    assert!(matches!(
        ChannelControl::discover_at(&empty, id, last).await,
        Err(Error::Channel { available: 0, .. })
    ));
    assert_eq!(empty.accesses.into_inner().unwrap(), [(last, None)]);
    // Then a valid channel with an unrepresentable data address fails after discovery.
    let bus = Probe::new(1);
    assert!(matches!(
        ChannelControl::discover_at(&bus, id, last).await,
        Err(Error::Geometry)
    ));
    assert_eq!(bus.accesses.into_inner().unwrap(), [(last, None)]);
    // A truncated count word must never reach the bus.
    let truncated = Probe::new(1);
    assert!(matches!(
        ChannelControl::discover_at(&truncated, id, last + 1).await,
        Err(Error::Geometry)
    ));
    assert!(truncated.accesses.into_inner().unwrap().is_empty());
}

#[tokio::test]
async fn discovery_requires_only_the_selected_channel_to_fit()
-> Result<(), Box<dyn std::error::Error>> {
    // Given a relocated device whose first channel ends at the final bus byte.
    let first = ChannelId::new(0);
    let offset = first.register_offset(2).ok_or("first channel")?;
    let base = u32::MAX - u32::try_from(offset + ChannelBlock::EXTENT - 1)?;
    let bus = Probe::new(2);
    // When the second channel is outside the bus, the first is still usable.
    ChannelControl::discover_at(&bus, first, base).await?;
    // Then even a one-byte truncation of the selected aperture must reject binding.
    assert!(matches!(
        ChannelControl::discover_at(&bus, first, base + 1).await,
        Err(Error::Geometry)
    ));
    assert_eq!(
        bus.accesses.into_inner().unwrap(),
        [(base, None), (base + 1, None)]
    );
    Ok(())
}
