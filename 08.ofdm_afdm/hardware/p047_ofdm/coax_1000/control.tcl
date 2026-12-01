# XSCT 2023.1. All board files are relative to this project's control.tcl.
set project_dir [file dirname [file normalize [info script]]]
set action [lindex $argv 0]
if {[llength $argv] != 1 || $action ni {configure start stop status}} {
    puts stderr "Usage: xsct control.tcl configure|start|stop|status"
    exit 1
}

proc select_cpu {} {targets -set -filter {name =~ "Cortex-A53 #0*"}}
proc select_psu {} {
    targets -set -filter {name == "PSU"}
    configparams force-mem-access 1
}
proc check_register {label address expected} {
    set actual [mrd -value $address]
    puts [format {%s 0x%08x = 0x%08x} $label $address $actual]
    if {$actual != $expected} {
        error [format {%s expected 0x%08x, read 0x%08x} $label $expected $actual]
    }
}
proc check_1g_profile {} {
    foreach {label address expected} {
        clock_locked 0x80000004 1    mode         0x80010018 1
        config_done  0x8001001c 1    clock_ticks  0x80010010 61440000
        dac_nco_hi   0x8004a094 0x3415
        dac_nco_mid  0x8004a098 0x5555
        dac_nco_lo   0x8004a09c 0x5555
        adc_nco_hi   0x8005a094 0xcbea
        adc_nco_mid  0x8005a098 0xaaaa
        adc_nco_lo   0x8005a09c 0xaaab
    } {
        check_register $label $address $expected
    }
}
proc configure_muted {} {
    global project_dir gate_cleanup
    set product [expr {[file isfile [file join $project_dir ofdm_1000.xpr]] ? "ofdm_1000" : "p047_ofdm"}]
    set bit [file join $project_dir ${product}.bit]
    set xsa [file join $project_dir ${product}.xsa]
    set fsbl [file join $project_dir firmware fsbl.elf]
    set app [file join $project_dir firmware p047_1g_muted.elf]
    set utils [file join $::env(XILINX_VITIS) scripts vitis util zynqmp_utils.tcl]
    foreach path [list $bit $xsa $fsbl $app $utils] {
        if {![file isfile $path]} {error "Missing 1 GHz configuration file: $path"}
    }

    select_psu
    check_register jtag_boot 0xff5e0200 0
    select_cpu
    catch {stop}
    select_psu
    source $utils
    rst -system
    after 3000
    targets -set -filter {name =~ "APU*"}
    reset_apu
    targets -set -filter {name == "PL"}
    fpga -file $bit
    targets -set -filter {name =~ "APU*"}
    loadhw -hw $xsa -mem-ranges [list {0x80000000 0xbfffffff} {0x400000000 0x5ffffffff} {0x1000000000 0x7fffffffff}] -regs
    select_cpu
    rst -processor
    dow $fsbl
    set bp [bpadd -addr &XFsbl_Exit]
    con -block -timeout 60
    bpremove $bp
    rst -processor
    dow $app

    # The FSBL has enabled the PL AXI clocks. The muted application never raises TX.
    select_psu
    set gate_cleanup 1
    mwr 0x80010004 0
    mwr 0x8001001c 0
    check_register TX_gate 0x80010004 0
    select_cpu
    configparams force-mem-access 0
    con
    select_psu
    set deadline [expr {[clock seconds] + 120}]
    while {[mrd -value 0x8001001c] != 1} {
        if {[mrd -value 0x80010004] != 0} {error "TX gate rose during 1 GHz initialization"}
        if {[clock seconds] >= $deadline} {error "Timed out waiting for 1 GHz initialization"}
        after 100
    }
}

set gate_cleanup 0
set failed [catch {
    connect
    if {$action eq "configure"} {
        configure_muted
    } else {
        select_psu
    }
    if {$action eq "stop"} {
        set gate_cleanup 1
        mwr 0x80010004 0
    } else {
        check_1g_profile
        if {$action eq "start"} {
            set gate_cleanup 1
            mwr 0x80010004 1
        }
    }
    set gate [mrd -value 0x80010004]
    if {$gate != 0 && $gate != 1} {error "Unexpected TX gate readback: $gate"}
    if {$action ne "status" && $gate != ($action eq "start")} {
        error "TX gate readback disagrees with $action"
    }
    puts [format {%s action=%s TX_gate=%d} [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}] $action $gate]
} message]
if {$failed && $gate_cleanup} {
    if {[catch {select_psu; mwr 0x80010004 0; check_register cleanup_gate 0x80010004 0} cleanup]} {
        puts stderr "TX gate could not be confirmed after error: $cleanup"
    }
}
catch {disconnect}
if {$failed} {puts stderr $message; exit 1}
puts "P047 1GHZ [string toupper $action] PASSED"
exit 0
