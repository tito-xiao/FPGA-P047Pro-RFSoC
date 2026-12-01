# XSCT: run one timed OFDM burst using the warm A53 helper built against the
# same 5.2 GHz firmware already on the board. No FSBL, reset or PL programming.
if {[llength $argv] ni {2 3} || [lindex $argv 0] ne "transmit"} {
    puts stderr "Usage: xsct run_5200_burst.tcl transmit <burst.elf> ?expected_seconds?"
    exit 1
}
set expected_seconds 8
if {[llength $argv] == 3} {set expected_seconds [lindex $argv 2]}
if {![string is integer -strict $expected_seconds] || $expected_seconds < 1 || $expected_seconds > 30} {
    puts stderr "Expected duration must match the timed firmware (1 to 30 seconds)"
    exit 1
}
set elf [file normalize [lindex $argv 1]]
set profile [file normalize [file join [file dirname [info script]] ../.. artifacts p047_ofdm_07test_20261126 profile_5200]]
set f [open [file join $profile status.addr] r]
set status_addr [string trim [read $f]]
close $f
proc read_ps {} {
    targets -set -filter {name == "PSU"}
    configparams force-mem-access 1
}
proc check_reg {label address expected} {
    set value [mrd -value $address]
    if {$value != $expected} {
        error [format "%s at 0x%08x: found 0x%08x, expected 0x%08x" $label $address $value $expected]
    }
}
proc stamp {} {
    set t [clock milliseconds]
    return [format "%s.%03d" [clock format [expr {$t / 1000}] -format {%Y-%m-%d %H:%M:%S}] [expr {$t % 1000}]]
}
set attempted 0
set failed [catch {
    if {![file isfile $elf]} {error "Missing burst firmware"}
    connect
    read_ps
    foreach {name addr value} [list profile $status_addr 0x52000001 gate 0x80010004 0 \
            mode 0x80010018 1 done 0x8001001c 1 clock 0x80000004 1 \
            multiplier 0x80000200 0x601 divider 0x80000208 18 \
            nco_hi 0x8004a094 0xe1b1 nco_mid 0x8004a098 0xc71c nco_lo 0x8004a09c 0x71c8] {
        check_reg $name $addr $value
    }
    targets -set -filter {name =~ "Cortex-A53 #0*"}
    catch {stop}
    configparams force-mem-access 0
    dow $elf
    read_ps
    mwr 0x02010000 0
    check_reg gate 0x80010004 0
    puts "[stamp] preflight complete; gate=0"
    targets -set -filter {name =~ "Cortex-A53 #0*"}
    configparams force-mem-access 0
    set attempted 1
    con
    read_ps
    set seen_on 0
    set checked_ten_seconds 0
    set deadline [expr {[clock milliseconds] + 1000 * ($expected_seconds + 4)}]
    while {[clock milliseconds] < $deadline} {
        set stage [mrd -value 0x02010000]
        set gate [mrd -value 0x80010004]
        if {$stage >= 0xbad00000} {error [format "A53 failed at stage 0x%08x; gate=%d" $stage $gate]}
        if {$gate == 1 && !$seen_on} {
            set seen_on 1
            set enabled_at [clock milliseconds]
            puts "[stamp] gate=1; DAC requested_uA=[mrd -value 0x02010004] readback_uA=[mrd -value 0x02010008] timer_Hz=[mrd -value 0x0201000c]"
            flush stdout
        }
        if {$gate == 1 && !$checked_ten_seconds && [clock milliseconds] - $enabled_at >= 10000} {
            puts "[stamp] gate=1; ten-second readback"
            flush stdout
            set checked_ten_seconds 1
        }
        if {$stage == 3 && $gate == 0} {break}
        after 40
    }
    if {!$seen_on || $stage != 3 || $gate != 0} {error "Incomplete timed burst: stage=$stage gate=$gate seen_on=$seen_on"}
    puts "[stamp] gate=0; A53 timed stop complete"
    set observed_ms [expr {[clock milliseconds] - $enabled_at}]
    if {abs($observed_ms - 1000 * $expected_seconds) > 1000} {
        error "Observed duration ${observed_ms}ms differs from expected ${expected_seconds}s"
    }
} message]
if {$attempted && $failed} {
    # Stop a possibly delayed helper before forcing the register back to zero.
    catch {targets -set -filter {name =~ "Cortex-A53 #0*"}; stop}
    if {[catch {read_ps; mwr 0x80010004 0; check_reg gate 0x80010004 0} reason]} {
        puts stderr "Emergency gate readback failed: $reason"
    } else {puts "[stamp] host cleared and verified gate=0"}
}
catch {disconnect}
if {$failed} {puts stderr $message; exit 1}
puts "P047 5200 TIMED BURST PASSED"
exit 0
