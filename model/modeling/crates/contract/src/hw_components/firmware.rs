use hw_model_schema::{register_map, register_schema};

register_schema! {
    #[short_description = "Firmware boot report"]
    #[description = "Firmware publishes state and error atomically. Host may only read this register. Reset restores Booting with no error; DMA resets do not reset firmware. This register does not grant DMA access."]
    pub register FirmwareBoot {
        width: 4,
        endian: Little,
        access: ReadWrite,
        reset: Zero(0),
        writable_mask: 0x0001_0003,
        fields: {
            #[description = "Firmware initializes after subsystem reset release; Ready means initialization completed, not that any particular DMA window is open."]
            state: 0..=1 => enum {
                variants: {
                    Booting = 0,
                    Ready = 1,
                    Failed = 2,
                },
            },
            #[description = "Initialization failure reported by firmware. A stuck CPU cannot report failure; Host must bound its wait. Runtime failures are not automatically converted into this field."]
            error: 16..=16 => enum {
                variants: {
                    None = 0,
                    WindowSetup = 1,
                },
            },
        },
    }
}

register_schema! {
    #[short_description = "Admin writes to DMA work registers"]
    #[description = "Firmware-only permission gate. Subsystem reset disables Admin writes. DMA and channel resets preserve the gate. Software serializes mutations of shared channel state."]
    pub register WorkWriteEnable {
        width: 4,
        endian: Little,
        access: ReadWrite,
        reset: Zero(0),
        writable_mask: 1,
        fields: {
            #[description = "One permits Admin writes using ordinary leaf permissions. Zero rejects Admin writes to mapped work registers. Host access and non-destructive Admin reads are independent of this bit."]
            enabled: 0..=0,
        },
    }
}

register_map! {
    #[short_description = "Firmware lifecycle status"]
    #[description = "Always accessible independently of DMA window permissions. Firmware can read/write; hardware denies all Host writes."]
    pub map FirmwareRegisters {
        alignment: 4,
        placements: [
            #[description = "One atomic firmware boot state and error report."]
            pub boot: FirmwareBoot,
            #[description = "Firmware-only write enable for the Admin port into DMA work registers."]
            pub work_write_enable: WorkWriteEnable,
        ],
    }
}
