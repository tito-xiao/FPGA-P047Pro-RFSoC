# XSCT 2023.1. A local ofdm_5200.xpr selects the J22-to-J14 RX/TX profile.
set here [file dirname [file normalize [info script]]]
set repo [file normalize [file join $here ../..]]
if {[file isdirectory [file join $repo 08.ofdm_afdm afdm_lab]]} {
    set repo [file join $repo 08.ofdm_afdm]
}
set root [file dirname $repo]
set profile [file join $repo artifacts p047_ofdm_07test_20261126 profile_5200]
set project [file join $root 07.test ofdm_1000]
set elf [file join $profile p047_ofdm_5200_muted.elf]
set fsbl [file join $root 05.code 4_RF 4_RF 2_PZ_RF47DR Vitis rfsoc_top export rfsoc_top sw rfsoc_top boot fsbl.elf]
set bit [file join $project ofdm_1000.bit]
set xsa [file join $project ofdm_1000.xsa]
set action [lindex $argv 0]
set coax [expr {[llength $argv] == 2 || [file isfile [file join $here ofdm_5200.xpr]]}]
set ready_tag 0x52000001
if {$coax} {
    set project [expr {[llength $argv] == 2 ? [file normalize [lindex $argv 1]] : $here}]
    set profile $project
    set bit [file join $project ofdm_5200.bit]
    set xsa [file join $project ofdm_5200.xsa]
    set elf [file join $project ofdm_5200.elf]
    set project_fsbl [file join $project sdk rf52 export rf52 sw rf52 boot fsbl.elf]
    if {[file isfile $project_fsbl]} {set fsbl $project_fsbl}
    set ready_tag 0x52000002
}
if {$action ni {configure readback status start stop} || [llength $argv] ni {1 2} ||
    (!$coax && $action ni {configure readback})} {
    error "Usage: xsct control.tcl configure|readback|start|stop|status ?coax_project?"
}
foreach file [list $elf $fsbl $bit $xsa [file join $profile status.addr]] {
    if {![file isfile $file]} {error "Missing $file"}
}
set f [open [file join $profile status.addr] r]
set status_addr [string trim [read $f]]
close $f
if {![regexp {^0x[[:xdigit:]]+$} $status_addr]} {error "Invalid ELF status address"}

proc cpu {} {targets -set -filter {name =~ "Cortex-A53 #0*"}}
proc psu {} {
    targets -set -filter {name == "PSU"}
    configparams force-mem-access 1
}
proc verify_gate {} {
    if {[mrd -value 0x80010004] != 0} {error "OFDM transmit gate is nonzero"}
}
proc configure_muted {} {
    global fsbl bit xsa elf status_addr pl_access_ready ready_tag
    cpu
    catch {stop}
    psu
    if {[mrd -value 0xff5e0200] != 0} {error "JTAG boot mode is required"}
    # The previous run was stopped. Cold AXI accesses before the FSBL can stall
    # the DAP. The replacement bitstream initializes the OFDM gate to zero.
    source D:/XIAO/Software/Xilinx/Vitis/2023.1/scripts/vitis/util/zynqmp_utils.tcl
    rst -system
    after 3000
    targets -set -filter {name =~ "APU*"}
    reset_apu
    targets -set -filter {name == "PL"}
    fpga -file $bit
    targets -set -filter {name =~ "APU*"}
    loadhw -hw $xsa -mem-ranges [list {0x80000000 0xbfffffff} {0x400000000 0x5ffffffff} {0x1000000000 0x7fffffffff}] -regs
    cpu
    rst -processor
    dow $fsbl
    set bp [bpadd -addr &XFsbl_Exit]
    con -block -timeout 60
    bpremove $bp
    rst -processor
    dow $elf
    psu
    set pl_access_ready 1
    mwr $status_addr 0
    mwr 0x80010004 0
    mwr 0x8001001c 0
    verify_gate
    cpu
    configparams force-mem-access 0
    con
    psu
    set deadline [expr {[clock seconds] + 120}]
    set previous -1
    while {1} {
        verify_gate
        set status [mrd -value $status_addr]
        if {$status != $previous} {puts [format "ELF status 0x%08x; TX gate 0" $status]}
        set previous $status
        if {$status == $ready_tag} {break}
        if {($status & 0xfff00000) == 0xbad00000} {
            error [format "RF configuration failed at step %d" [expr {$status & 0xffff}]]
        }
        if {[clock seconds] >= $deadline} {error "Timed out waiting for muted RF configuration"}
        after 100
    }
}
proc readback {{require_muted 1}} {
    global status_addr ready_tag coax
    psu
    if {$require_muted} {verify_gate}
    foreach {name addr expected} [list profile $status_addr $ready_tag \
            mode 0x80010018 1 config_done 0x8001001c 1 \
            mmcm_locked 0x80000004 1 mmcm_multiplier 0x80000200 0x601 mmcm_divider 0x80000208 18] {
        set value [mrd -value $addr]
        puts [format "%s = 0x%08x" $name $value]
        if {$value != $expected} {error "Unexpected $name"}
    }
    set raw 0
    set hexword ""
    foreach address {0x8004a094 0x8004a098 0x8004a09c} {
        set part [expr {[mrd -value $address] & 0xffff}]
        append hexword [format "%04x" $part]
        set raw [expr {($raw << 16) | $part}]
    }
    set signed [expr {$raw >= (1 << 47) ? $raw - (1 << 48) : $raw}]
    set effective [expr {$signed * 5898.24 / (1 << 48)}]
    puts [format "DAC tile 1 block 0 NCO word 0x%s; effective %.6f MHz; zone-2 image %.6f MHz" \
                   $hexword $effective [expr {5898.24 + $effective}]]
    if {abs($effective + 698.24) > 0.005} {error "Unexpected DAC NCO tuning word"}
    if {$coax} {
        set raw 0
        foreach address {0x8005a094 0x8005a098 0x8005a09c} {
            set raw [expr {($raw << 16) | ([mrd -value $address] & 0xffff)}]
        }
        set signed [expr {$raw >= (1 << 47) ? $raw - (1 << 48) : $raw}]
        set ddc [expr {$signed * 4915.2 / (1 << 48)}]
        puts [format "ADC J14 NCO 0x%012llx: %.6f MHz; zone-3 center %.6f MHz" $raw $ddc [expr {4915.2-$ddc}]]
        if {abs($ddc + 284.8) > 0.005 || [mrd -value 0x80010010] != 61440000} {
            error "Unexpected ADC tuning or sample clock"
        }
    }
    if {$require_muted} {verify_gate; puts "P047 5200 MUTED READBACK PASSED"}
}
set pl_access_ready 0
connect
set failed [catch {
    if {$action eq "configure"} {configure_muted}
    if {$action eq "stop"} {
        psu
        mwr 0x80010004 0
        verify_gate
    } else {
        readback [expr {$action in {configure readback}}]
        if {$action eq "start"} {
            set pl_access_ready 1
            mwr 0x80010004 1
            if {[mrd -value 0x80010004] != 1} {error "TX gate did not open"}
        }
    }
    puts [format "%s action=%s TX_gate=%d" [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}] $action [mrd -value 0x80010004]]
} message opts]
if {$failed && $action in {configure start} && $pl_access_ready} {
    catch {cpu; stop}
    catch {psu; mwr 0x80010004 0; verify_gate}
}
disconnect
if {$failed} {puts stderr $message; exit 1}
puts "P047 5200 [string toupper $action] PASSED"
