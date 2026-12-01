# Run the project's existing XSCT board controls from the Vivado Tcl interpreter.
proc p047_vivado_tx {action} {
    if {$action ni {start stop status configure}} {error "Unknown OFDM action: $action"}
    set open_project [current_project -quiet]
    if {$open_project eq "" || [get_property NAME $open_project] ne "ofdm_5200"} {
        error "Open ofdm_5200.xpr first."
    }
    set project [file normalize [get_property DIRECTORY $open_project]]
    set xsct [file join [file dirname [file dirname $::env(XILINX_VIVADO)]] Vitis 2023.1 bin xsct.bat]
    if {![file isfile $xsct]} {error "Vitis 2023.1 XSCT not found: $xsct"}
    puts "P047 OFDM 5.200 GHz: $action"
    puts [exec $::env(COMSPEC) /d /c call $xsct [file join $project control.tcl] $action $project 2>@1]
}
