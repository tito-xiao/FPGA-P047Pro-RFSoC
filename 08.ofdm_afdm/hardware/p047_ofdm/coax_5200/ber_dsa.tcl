# XSCT for the production ZU47DR, dual ADC tile 1, logical block 0 (J14).
# Uses the rfdc_v12_0 XRFdc_SetDSA register sequence on both interleaved converter slices.
# The transmitter is only enabled by the separate project start.tcl after wiring is confirmed.
set action [lindex $argv 0]
if {$action ni {inspect set restore} || [llength $argv] != ($action eq "inspect" ? 1 : 3)} {
    error "Usage: xsct ber_dsa.tcl inspect | set <0..27 dB> <snapshot> | restore <unused> <snapshot>"
}
set project [file normalize [file join [file dirname [info script]] ../../../.. 07.test ofdm_5200]]
set f [open [file join $project status.addr] r]
set profile_addr [string trim [read $f]]
close $f
proc check {value wanted name} {
    if {$value != $wanted} {error [format "%s read 0x%x, expected 0x%x" $name $value $wanted]}
}
set result [catch {
    connect
    targets -set -filter {name == "PSU"}
    configparams force-mem-access 1
    check [mrd -value $profile_addr] 0x52000002 profile
    check [mrd -value 0x8001001c] 1 configured
    check [mrd -value 0x80000004] 1 mmcm_locked
    foreach {addr expect} {0x8005a094 0xf12a 0x8005a098 0xaaaa 0x8005a09c 0xaaab} {
        check [expr {[mrd -value $addr] & 0xffff}] $expect adc_nco
    }
    # ADC tile 1 DRP + HSCOM + EFUSE_2. Match the availability check in XRFdc_GetDSA.
    check [expr {[mrd -value 0x8005bd44] & 0x0400}] 0 dsa_availability
    set addresses {0x80058244 0x80058248}
    set current {}
    foreach a $addresses {lappend current [expr {[mrd -value $a] + 0}]}
    puts "Previous J14 DSA words: $current; gate [mrd -value 0x80010004]"
    if {$action ne "inspect"} {
        set path [lindex $argv 2]
        mwr 0x80010004 0
        check [mrd -value 0x80010004] 0 tx_gate
        if {$action eq "set"} {
            set attenuation [lindex $argv 1]
            if {![string is integer -strict $attenuation] || $attenuation < 0 || $attenuation > 27} {
                error "Unsupported production DSA attenuation"
            }
            if {![file exists $path]} {
                # This specific application initializes J14 at 0 dB (production code 27).
                foreach value $current {check [expr {$value & 31}] 27 initial_dsa}
                set f [open $path {WRONLY CREAT EXCL}]
                puts $f $current
                close $f
            }
            set desired {}
            foreach value $current {
                lappend desired [expr {($value & ~0x3f) | 0x20 | (27 - $attenuation)}]
            }
        } else {
            set f [open $path r]
            set desired [string trim [read $f]]
            close $f
            if {[llength $desired] != 2} {error "Incomplete saved J14 settings"}
            foreach value $desired {check [expr {$value & 31}] 27 saved_0db}
        }
        foreach a $addresses v $desired {mwr $a $v}
        set trigger_addr 0x80058254
        mwr $trigger_addr [expr {[mrd -value $trigger_addr] | 1}]
        after 100
        foreach a $addresses v $desired {check [mrd -value $a] $v dsa_readback}
        puts "DSA_READBACK_DB=[expr {27-([lindex $desired 0] & 31)}] DSA_WORDS=$desired TX_gate=[mrd -value 0x80010004]"
    }
} reason]
catch {disconnect}
if {$result} {puts stderr $reason; exit 1}
puts "J14 DSA [string toupper $action] COMPLETED"
exit 0

