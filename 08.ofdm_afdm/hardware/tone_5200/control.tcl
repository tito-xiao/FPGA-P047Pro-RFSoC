# XSCT 2023.1, one action per invocation.
set dir [file dirname [file normalize [info script]]]
set action [lindex $argv 0]
if {[llength $argv] != 1 || $action ni {configure start stop status}} {
    error "Usage: xsct control.tcl configure|start|stop|status"
}
set f [open [file join $dir status.addr] r]
set profile_addr [string trim [read $f]]
close $f
if {![regexp {^0x[[:xdigit:]]+$} $profile_addr]} {error "Invalid firmware status address"}
proc cpu {} {targets -set -filter {name =~ "Cortex-A53 #0*"}}
proc psu {} {
    targets -set -filter {name == "PSU"}
    configparams force-mem-access 1
}
proc check_design {} {
    if {[mrd -value 0x80010100] != 0x43573532} {error "J22 CW design not loaded. Run configure.tcl."}
}
proc gate {value} {
    check_design
    mwr 0x80010004 $value
    if {[mrd -value 0x80010004] != $value} {error "TX gate readback failed"}
}
proc configure {} {
    global dir profile_addr
    foreach n {tone_5200.bit tone_5200.xsa fsbl.elf rf_init.elf} {
        if {![file isfile [file join $dir $n]]} {error "Missing $n"}
    }
    psu
    if {[mrd -value 0xff5e0200] != 0} {error "Set P047Pro to JTAG boot mode"}
    source [file join $::env(XILINX_VITIS) scripts vitis util zynqmp_utils.tcl]
    cpu
    catch {stop}
    psu
    rst -system
    after 3000
    targets -set -filter {name =~ "APU*"}
    reset_apu
    targets -set -filter {name == "PL"}
    fpga -file [file join $dir tone_5200.bit]
    targets -set -filter {name =~ "APU*"}
    loadhw -hw [file join $dir tone_5200.xsa] -mem-ranges [list {0x80000000 0xbfffffff} {0x400000000 0x5ffffffff} {0x1000000000 0x7fffffffff}] -regs
    cpu
    rst -processor
    dow [file join $dir fsbl.elf]
    set bp [bpadd -addr &XFsbl_Exit]
    con -block -timeout 60
    bpremove $bp
    rst -processor
    dow [file join $dir rf_init.elf]
    psu
    gate 0
    mwr 0x8001001c 0
    mwr $profile_addr 0
    cpu
    configparams force-mem-access 0
    con
    psu
    set timeout [expr {[clock seconds] + 120}]
    while {1} {
        set status [mrd -value $profile_addr]
        if {[mrd -value 0x80010004] != 0} {gate 0; error "Unexpected TX gate during initialization"}
        if {$status == 0x52000002} {return}
        if {($status & 0xfff00000) == 0xbad00000} {error [format "RF init failed: %08x" $status]}
        if {[clock seconds] >= $timeout} {error "Timeout during RF initialization"}
        after 100
    }
}
proc check_profile {} {
    global profile_addr
    check_design
    foreach {addr expected} [list $profile_addr 0x52000002 0x80010018 1 0x8001001c 1 0x80000004 1] {
        if {[mrd -value $addr] != $expected} {error "Unexpected RF profile/clock status at $addr"}
    }
    set raw 0
    foreach addr {0x8004a094 0x8004a098 0x8004a09c} {
        set raw [expr {($raw << 16) | ([mrd -value $addr] & 0xffff)}]
    }
    set signed [expr {$raw & (1 << 47) ? $raw - (1 << 48) : $raw}]
    set mhz [expr {5898.24 + $signed * 5898.24 / (1 << 48)}]
    if {abs($mhz - 5200) > 0.005} {error "Unexpected DAC tuning word"}
    puts [format "J22 configured frequency %.6f MHz" $mhz]
}
connect
set rc [catch {
    if {$action eq "configure"} {configure}
    psu
    if {$action eq "stop"} {
        gate 0
    } else {
        check_profile
        if {$action eq "start"} {gate 1}
    }
    puts [format "CW %s TX_gate=%d" $action [mrd -value 0x80010004]]
} msg]
disconnect
if {$rc} {puts stderr $msg; exit 1}
