# Loaded from this project's vivado_tx directory in the Vivado Tcl interpreter.
namespace eval ::p047_ofdm_1g {
    variable project_dir [file dirname [file dirname [file normalize [info script]]]]
}
proc p047_vivado_tx {action} {
    set project $::p047_ofdm_1g::project_dir
    set opened [current_project -quiet]
    if {$opened eq "" || [get_property NAME $opened] ne "ofdm_1000" ||
        ![string equal -nocase [file normalize [get_property DIRECTORY $opened]] $project]} {
        error "Open [file join $project ofdm_1000.xpr] first."
    }
    set xsct [file normalize [file join $::env(XILINX_VIVADO) .. .. Vitis 2023.1 bin xsct.bat]]
    if {![file isfile $xsct]} {error "Vitis 2023.1 XSCT not found: $xsct"}
    puts "P047 OFDM 1.000 GHz: $action"
    puts [exec $::env(COMSPEC) /d /c call $xsct [file join $project control.tcl] $action 2>@1]
}
