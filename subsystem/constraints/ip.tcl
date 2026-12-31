# The subsystem owns the one-way publication and sticky stop protocols.
# Instance paths are relative to the integrating design, never a fixed top.
variable source_names {}
proc set_source_names {resolver} {
    variable source_names
    set source_names $resolver
}
proc validate {spec} {
    if {[dict get $spec cell] ni {Publication RegisterStop}} {
        error "Unknown managed crossing"
    }
}
proc registers {clock prefix} {
    variable source_names
    set result ""
    foreach_in_collection cell [all_registers -clock $clock -cells] {
        set names [list [get_object_name $cell]]
        if {[llength $source_names]} {lappend names {*}[{*}$source_names $cell]}
        foreach name $names {
            if {[string first $prefix $name] == 0} {
                set result [add_to_collection $result $cell]
                break
            }
        }
    }
    if {[sizeof_collection $result] == 0} {error "Missing crossing registers for $prefix"}
    return $result
}
proc synchronizer_cells {chains} {
    return [::rtl_ip::invoke my_common_cell synchronizer_cells $chains]
}
proc describe {scope source destination spec} {
    validate $spec
    set budget [dict get $spec max_delay]
    set paths {}
    if {[dict get $spec cell] eq "Publication"} {
        # One retained payload, one request toggle and one returning ACK.
        set src [registers $source $scope/]
        set dst [registers $destination $scope/]
        lappend paths [dict create scope $scope kind payload from $src to $dst \
            source $source destination $destination max_delay $budget \
            payload [registers $source $scope/latched_data]]
        lappend paths [dict create scope $scope kind ack from $dst to $src \
            source $destination destination $source max_delay $budget]
        set chains [list [list $scope/u_s_to_d $destination 2] [list $scope/u_d_to_s $source 2]]
    } else {
        # Both frontends share the core stop latch. Each has its own receipt.
        set chains [list [list $scope/request $destination 2] [list $scope/receipt $source 2]]
        foreach signal [list [file dirname $scope]/stopping $scope/done] \
                launch [list $source $destination] chain $chains {
            set from [registers $launch $signal]
            if {[sizeof_collection $from] != 1} {error "Ambiguous stop register $signal"}
            lappend paths [dict create scope $scope kind stop from $from \
                to [synchronizer_cells [list $chain]] source $launch \
                destination [lindex $chain 1] max_delay $budget]
        }
    }
    return [dict create paths $paths chains $chains]
}
return [dict create set_source_names [namespace current]::set_source_names \
    validate [namespace current]::validate describe [namespace current]::describe \
    synchronizer_cells [namespace current]::synchronizer_cells]
