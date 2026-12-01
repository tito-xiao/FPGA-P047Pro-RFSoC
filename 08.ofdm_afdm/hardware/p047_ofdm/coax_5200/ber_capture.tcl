# Capture raw ADC and unfiltered FPGA CRC decisions at one measured receiver setting.
# Usage: vivado -mode batch -source ber_capture.tcl -tclargs parent_dir unique_name attenuation n_off n_on
if {[llength $argv] != 5} {error "Expected parent_dir unique_name dsa_db background_records signal_records"}
lassign $argv parent name attenuation n_off n_on
set parent [file normalize $parent]
set output [file join $parent $name]
if {[file exists $output]} {error "Capture directory already exists: $output"}
foreach n [list $n_off $n_on] {
    if {![string is integer -strict $n] || $n < 1} {error "Invalid number of captures"}
}
set here [file dirname [file normalize [info script]]]
set project [file normalize [file join $here ../../../.. 07.test ofdm_5200]]
set xsct D:/XIAO/Software/Xilinx/Vitis/2023.1/bin/xsct.bat
set saved_dsa [file join $parent original_j14_dsa.txt]
file mkdir $output

proc control {script args} {
    global xsct
    puts [exec $xsct $script {*}$args 2>@1]
}

proc attach_ila {} {
    global project cable
    open_hw_target $cable
    set device [get_hw_devices -quiet {*zu47dr*}]
    if {[llength $device] != 1} {error "Expected one ZU47DR board"}
    set_property PROBES.FILE [file join $project ofdm_5200.ltx] $device
    refresh_hw_device $device
    set ila [get_hw_ilas -of_objects $device]
    if {[llength $ila] != 1} {error "Expected one hardware ILA"}
    set fs {}
    foreach probe [get_hw_probes -of_objects $ila] {
        set base [file tail [get_property NAME $probe]]
        if {[string match "ofdm_probe_samples*" $base] || [string match "ofdm_probe_flags*" $base]} {
            set_property DISPLAY_RADIX HEX $probe
            if {[string match "ofdm_probe_flags*" $base]} {set fs $probe}
        }
    }
    if {[llength $fs] != 1} {error "Missing receiver flags bus"}
    set_property CONTROL.WINDOW_COUNT 1 $ila
    set_property CONTROL.DATA_DEPTH 1024 $ila
    set_property CONTROL.CAPTURE_MODE ALWAYS $ila
    set_property CONTROL.TRIGGER_POSITION 512 $ila
    return [list $ila $fs]
}

proc capture_raw {ila tag count} {
    global output
    for {set i 0} {$i < $count} {incr i} {
        run_hw_ila -trigger_now $ila
        wait_on_hw_ila -timeout 0.5 $ila
        set data [upload_hw_ila_data $ila]
        write_hw_ila_data -csv_file [file join $output [format "%s_%04d.csv" $tag $i]] $data
    }
    puts "DATA_COMPLETE $tag $count ADC windows of 4096 complex samples each"
}

proc capture_decisions {ila flags} {
    global output
    # Trigger and store every frame_done, independent of the value of crc_ok.
    set done_mask [format {eq26'b%s1%s} [string repeat X 11] [string repeat X 14]]
    set_property CONTROL.TRIGGER_POSITION 0 $ila
    set_property CONTROL.CAPTURE_MODE BASIC $ila
    set_property CAPTURE_COMPARE_VALUE $done_mask $flags
    set_property TRIGGER_COMPARE_VALUE $done_mask $flags
    run_hw_ila $ila
    wait_on_hw_ila -timeout 0.5 $ila
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -csv_file [file join $output pl_decisions.csv] $data
    set_property CONTROL.CAPTURE_MODE ALWAYS $ila
    set_property TRIGGER_COMPARE_VALUE [format {eq26'b%s} [string repeat X 26]] $flags
    puts "DATA_COMPLETE PL decision window"
}

set must_restore 0
set status [catch {
    set must_restore 1
    control [file join $here ber_dsa.tcl] set $attenuation $saved_dsa
    open_hw_manager
    connect_hw_server -url localhost:3121
    set cable [get_hw_targets -quiet {*210203859289A*}]
    if {[llength $cable] != 1} {error "Expected the P047Pro Digilent cable"}
    lassign [attach_ila] ila flags
    capture_raw $ila off $n_off
    close_hw_target $cable
    control [file join $project control.tcl] start
    lassign [attach_ila] ila flags
    capture_raw $ila on $n_on
    capture_decisions $ila $flags
    close_hw_target $cable
} reason]
catch {close_hw_target}
catch {disconnect_hw_server}
catch {close_hw_manager}
if {$must_restore && [file isfile $saved_dsa]} {
    if {[catch {control [file join $here ber_dsa.tcl] restore 0 $saved_dsa} cleanup]} {
        puts stderr "Restore failed: $cleanup"
        catch {control [file join $project control.tcl] stop}
        exit 1
    }
}
if {$status} {puts stderr $reason; exit 1}
set f [open [file join $output capture_complete.txt] w]
puts $f [list $attenuation $n_off $n_on [clock format [clock seconds] -format {%Y-%m-%dT%H:%M:%S%z}]]
close $f
puts "P047 BER capture complete at $attenuation dB; initial DSA restored and TX gate 0"
exit 0

