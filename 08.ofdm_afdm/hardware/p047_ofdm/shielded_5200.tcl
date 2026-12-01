# Live control of the already configured 5.2 GHz OFDM profile during the
# closed RF shield-box experiment. This script loads no firmware or bitstream.
if {[llength $argv] != 1 || [lindex $argv 0] ni {start status stop}} {
    puts stderr "Usage: xsct shielded_5200.tcl start|status|stop"
    exit 1
}
set action [lindex $argv 0]
set gate_addr 0x80010004
set repo [file normalize [file join [file dirname [info script]] ../..]]
set changed 0
set failed [catch {
    connect
    targets -set -filter {name == "PSU"}
    configparams force-mem-access 1
    if {$action ne "stop"} {
        set f [open [file join $repo artifacts p047_ofdm_07test_20261126 profile_5200 status.addr] r]
        set profile_addr [string trim [read $f]]
        close $f
        foreach {name addr expected} [list profile $profile_addr 0x52000001 \
                mode 0x80010018 1 configured 0x8001001c 1 clock_lock 0x80000004 1 \
                clock_mult 0x80000200 0x601 clock_div 0x80000208 18 \
                nco_hi 0x8004a094 0xe1b1 nco_mid 0x8004a098 0xc71c nco_lo 0x8004a09c 0x71c8] {
            set value [mrd -value $addr]
            if {$value != $expected} {error [format "%s: found 0x%x, expected 0x%x" $name $value $expected]}
        }
        # RFdc Gen3 GetOutputCurr uses MC_CFG3[15:6] in DAC tile 1, block 0.
        set code [expr {([mrd -value 0x8004a1d0] & 0xffc0) >> 6}]
        set current [expr {int(1400 + 43.75 * $code)}]
        puts "profile_MHz=5200.000000 DAC_full_scale_uA=$current"
        if {$action eq "start" && $code != 19} {error "DAC current differs from the tested 2231 uA setting"}
    }
    set previous [mrd -value $gate_addr]
    if {$action eq "start" && $previous == 0} {
        set changed 1
        mwr $gate_addr 1
    } elseif {$action eq "stop"} {
        mwr $gate_addr 0
    }
    set gate [mrd -value $gate_addr]
    puts [format {%s action=%s initial_gate=%d gate=%d} \
        [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}] $action $previous $gate]
    if {($action eq "start" && $gate != 1) || ($action eq "stop" && $gate != 0)} {error "Gate readback failed"}
} message]
if {$failed && $changed} {
    if {[catch {mwr $gate_addr 0; set rollback [mrd -value $gate_addr]} reason]} {
        puts stderr "Gate rollback could not be verified: $reason"
    } else {puts stderr "Gate after rollback: $rollback"}
}
catch {disconnect}
if {$failed} {puts stderr $message; exit 1}
puts "P047 5200 [string toupper $action] PASSED"
exit 0
