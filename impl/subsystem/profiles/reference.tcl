# Compose the physical reference board around the existing split DMA profile.
# Resolve once at snapshot creation, before any implementation adapter runs.
proc reference {dma contexts} {
    if {![regexp {^(0|[1-9][0-9]{0,2})$} $contexts] || $contexts > 255} {
        error "Reference board CONTEXTS must be in 0..255"
    }
    set profile [dict replace $dma top pdma_subsystem_ManagedReference parameters [dict create CONTEXTS $contexts]]
    set channels [dict get $dma configuration channels]
    set functions 2
    dict set profile memories copy_buffer instance system/[dict get $dma memories copy_buffer instance]
    dict set profile crossings {}
    dict for {scope spec} [dict get $dma crossings] {
        dict set profile crossings system/$scope $spec
    }
    foreach {clock role endpoint} {work_clk work pf admin_clk admin firmware} {
        # Both management and DMA AXI-Lite interfaces use the board's 32-bit type.
        set ports {}
        dict for {direction pins} [dict get $dma ports $clock] {
            dict for {pin width} $pins {
                set suffix [string range $pin [string first . $pin] end]
                set base [expr {$role eq "admin" ? "admin" : "work_cfg"}]
                dict set ports $direction $base$suffix $width
                dict set ports $direction $endpoint$suffix $width
            }
        }
        dict set profile ports $clock $ports
        dict set profile crossings system/management/${endpoint}_endpoint/crossing [dict create \
            provider my_common_cell cell DuplexMailbox source $clock destination core_clk max_delay 0.5]
        dict set profile crossings system/${role}_cutoff [dict create provider pdma_subsystem \
            cell RegisterStop source core_clk destination $clock max_delay 0.5]
    }
    foreach target {work admin memory} clock {work_clk admin_clk bus_clk} {
        dict set profile crossings system/management/publish_$target [dict create provider pdma_subsystem \
            cell Publication source core_clk destination $clock max_delay 0.5]
    }
    dict set profile ports core_clk input {quiesce_req 1}
    dict set profile ports core_clk output [dict create quiesce_ack 1 gate 1 opened $channels \
        owner [expr {32*$channels}] irq [expr {$channels*$functions}] fatal_irq 1 fatal 1]
    foreach address {ar aw} {
        dict set profile ports work_clk input work_${address}_function 32
        dict set profile ports bus_clk output memory_${address}_function 32
        dict set profile ports bus_clk output memory_${address}_access 22
    }
    foreach signal {response_irq event_irq} {dict set profile ports work_clk output $signal 1}
    foreach {signal width} {request_irq 1 control_enabled 1 address_space 32 pasid 32} {
        dict set profile ports admin_clk output $signal $width
    }
    return $profile
}
set base [file dirname [info script]]
set dma [source [file join $base ../../dma/profiles/core.tcl]]
puts [list return [reference $dma [lindex $argv 0]]]
