set root [file normalize [file join [file dirname [info script]] ../../..]]
source [file join $root tools/rtl-flow/ip/runtime.tcl]
set snapshot [lindex $argv 1]
if {$snapshot eq ""} {error "Supply evidence directory and resource snapshot"}
rtl_ip::load [file join $snapshot ip-manifest.tcl]
source [file join $root tools/rtl-flow/implementation/profile.tcl]
set profile [profile::read [file join $root impl/dma/profiles/core.tcl]]
set directory [lindex $argv 0]
if {$directory eq "" || [file exists $directory]} {error "Supply a new evidence directory"}
file mkdir $directory
set variants [list \
    [dict replace $profile clocks {}] \
    [dict set profile clocks reg_clk period 0] \
]
# Build each mutation from the actual profile, preserving other dimensions.
set base [profile::read [file join $root impl/dma/profiles/core.tcl]]
set changed $base
dict set changed ports core_clk output fatal_irq 0
lappend variants $changed
set changed $base
dict set changed ports unknown input data 1
lappend variants $changed
set changed $base
dict set changed reset_groups cold {reg_rst_n nonexistent}
lappend variants $changed
foreach {field value} {source unknown destination reg_clk max_delay 0 max_delay 2} {
    set changed $base
    dict set changed crossings dma/config_port/crossing $field $value
    lappend variants $changed
}
foreach {name value} {CHANNEL_COUNT nope bad-name 2 CHANNEL_COUNT {2;exit}} {
    set changed $base
    dict set changed parameters $name $value
    lappend variants $changed
}
set index 0
foreach {field value} {depth 2 depth 3 depth 0 max_delay 0 max_delay 2 destination unknown} {
    set changed $base
    dict set changed crossings dma/hardware/transport/read_crossing $field $value
    lappend variants $changed
}
foreach {field value} {provider absent cell UnknownCell} {
    set changed $base
    dict set changed crossings dma/hardware/transport/write_crossing $field $value
    lappend variants $changed
}
foreach {field value} {depth 0 width -1 clock unknown kind RamAsync provider bad-name instance */ram} {
    set changed $base
    dict set changed memories copy_buffer $field $value
    lappend variants $changed
}
set changed $base
dict set changed memories duplicate [dict get $base memories copy_buffer]
lappend variants $changed
foreach variant $variants {
    set path [file join $directory invalid-$index.tcl]
    set fd [open $path w]
    puts $fd [list return $variant]
    close $fd
    if {![catch {profile::read $path} reason] || ![string match {PDMA_PROFILE:*} $reason]} {
        error "Invalid profile accepted: $index $reason"
    }
    incr index
}
puts "PDMA_PROFILE_TEST_PASS negatives=$index"

# Every supported count changes real storage/ports and the elaboration input.
for {set count 1} {$count <= 8} {incr count} {
    set ::env(PDMA_CHANNEL_COUNT) $count
    set current [profile::read [file join $root impl/dma/profiles/core.tcl]]
    if {[dict get $current configuration channels] != $count ||
        [dict get $current memories copy_buffer depth] != 8*$count ||
        [dict get $current ports core_clk input timer_value] != 64 ||
        [dict get $current ports core_clk input timer_available] != 1 ||
        [dict get $current ports core_clk input maint_context] != 32 ||
        [dict get $current ports core_clk input maint_channels] != $count ||
        [dict get $current ports core_clk output maint_status] != 3 ||
        [dict get $current ports core_clk output maint_failed] != $count ||
        [dict get $current ports core_clk output irq] != $count} {error "Incorrect channel profile $count"}
}
foreach invalid {0 9 -1 2.0 02 nope} {
    set ::env(PDMA_CHANNEL_COUNT) $invalid
    if {![catch {profile::read [file join $root impl/dma/profiles/core.tcl]} reason] ||
        ![string match {PDMA_PROFILE:*} $reason]} {error "Invalid channel count accepted"}
}
unset ::env(PDMA_CHANNEL_COUNT)
puts "PDMA_CHANNEL_PROFILES_PASS counts=1..8 invalid=6"

# Each bus owns its own external pins and one crossing to the same core.
set path [file join $directory split.tcl]
set fd [open $path w]
puts $fd [list return [dict replace [dict get $base configuration] register_ports 2]]
close $fd
set ::env(PDMA_RTL_CONFIGURATION) $path
set split [profile::read [file join $root impl/dma/profiles/core.tcl]]
unset ::env(PDMA_RTL_CONFIGURATION)
if {[lsort [dict keys [dict get $split clocks]]] ne {admin_clk bus_clk core_clk work_clk} ||
    [dict size [dict get $split crossings]] != 6} {error "Unexpected split clock or crossing set"}
foreach profile [list $base $split] {
    foreach lane {fetch read write response} {
        set crossing [dict get $profile crossings dma/hardware/transport/${lane}_crossing]
        set returning [expr {$lane eq "response"}]
        set depth [expr {$returning ? "receipt_depth" : "request_depth"}]
        if {[dict get $crossing source] ne ($returning ? "bus_clk" : "core_clk") ||
            [dict get $crossing destination] ne ($returning ? "core_clk" : "bus_clk") ||
            [dict get $crossing depth] != [dict get $profile configuration $depth] ||
            [dict get $crossing max_delay] != 0.5} {error "Incorrect $lane crossing"}
    }
}
foreach role {work admin} {
    set clk ${role}_clk
    set crossing [dict get $split crossings dma/${role}_port/crossing]
    if {[dict get $crossing source] ne $clk || [dict get $crossing destination] ne "core_clk" ||
        [dict get $split clocks $clk reset] ne "${role}_rst_n"} {error "Incorrect $role CDC or reset domain"}
    dict for {direction signals} [dict get $base ports reg_clk] {
        dict for {pin width} $signals {
            if {[dict get $split ports $clk $direction ${role}_$pin] != $width} {error "Incorrect $role pin $pin"}
        }
    }
}
puts "PDMA_SPLIT_PROFILE_PASS"
