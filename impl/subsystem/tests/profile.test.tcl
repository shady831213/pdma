# This checks the integration contract. The static and synthesis adapters
# independently check port widths, endpoints and timed paths in the real design.
set root [file normalize [file join [file dirname [info script]] ../../..]]
if {$argc != 2} {error "Supply a reference snapshot and expected context count"}
lassign $argv snapshot contexts
source [file join $root tools/rtl-flow/ip/runtime.tcl]
source [file join $root tools/rtl-flow/implementation/profile.tcl]
rtl_ip::load [file join $snapshot ip-manifest.tcl]
set design [profile::read [file join $snapshot reference.tcl]]
proc expect {actual expected} {
    if {$actual ne $expected} {error "Expected '$expected', got '$actual'"}
}
expect [dict get $design top] pdma_subsystem_ManagedReference
expect [dict get $design parameters CONTEXTS] $contexts
expect [dict size [dict get $design clocks]] 4
expect [lsort [dict get $design reset_groups cold]] {admin_rst_n bus_rst_n core_rst_n work_rst_n}
set bits 0
foreach pin [profile::ports $design] {
    lassign $pin name width direction clock
    incr bits $width
    set pins($name) [list $direction $width $clock]
}
expect $bits 1368
foreach {name spec} {
    work_aw_function {input 32 work_clk}
    pf.rdata {output 32 work_clk}
    work_cfg.wdata {input 32 work_clk}
    firmware.rdata {output 32 admin_clk}
    admin.wdata {input 32 admin_clk}
    memory_ar_access {output 22 bus_clk}
    memory_aw_function {output 32 bus_clk}
    memory.wdata {output 64 bus_clk}
    request_irq {output 1 admin_clk}
    event_irq {output 1 work_clk}
    irq {output 4 core_clk}
    quiesce_req {input 1 core_clk}
    quiesce_ack {output 1 core_clk}
} {
    expect $pins($name) $spec
}
set ram [dict get $design memories copy_buffer]
expect [dict get $ram instance] system/dma/core/datapath/execution/copy/buffers/u_ram
expect [list [dict get $ram depth] [dict get $ram width]] {16 512}
set crossings [dict get $design crossings]
expect [dict size $crossings] 13
foreach {name domain} {work work_clk admin admin_clk memory bus_clk} {
    set scopes [list system/management/publish_$name]
    if {$name ne "memory"} {lappend scopes system/${name}_cutoff}
    foreach scope $scopes {
        set spec [dict get $crossings $scope]
        expect [dict get $spec source] core_clk
        expect [dict get $spec destination] $domain
        expect [dict get $spec max_delay] 0.5
    }
}
if {![catch {rtl_ip::invoke pdma_subsystem validate {cell Unknown}} reason] ||
        $reason ne "Unknown managed crossing"} {error "Unexpected binding accepted"}
puts "Managed reference profile verified ($contexts contexts)"
