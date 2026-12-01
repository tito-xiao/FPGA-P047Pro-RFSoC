proc tone_action {action} {
    set prj [current_project -quiet]
    if {$prj eq "" || [get_property NAME $prj] ne "tone_5200"} {error "Open tone_5200.xpr first"}
    set script [file join [get_property DIRECTORY $prj] control.tcl]
    set vitis [file join [file dirname [file dirname $::env(XILINX_VIVADO)]] Vitis 2023.1]
    puts [exec $::env(COMSPEC) /d /c call [file join $vitis bin xsct.bat] $script $action 2>@1]
}
