# Run only after UART reports initialization and the ADC stream clock is active.
set here [file dirname [file normalize [info script]]]
set project $here
set out [file normalize [lindex $argv 0]]
proc unique {items label} {
    if {[llength $items] != 1} {error "Expected one $label, got: $items"}
    return [lindex $items 0]
}
open_hw_manager
connect_hw_server -url localhost:3121
set cable [unique [get_hw_targets -quiet {*210203859289A*}] cable]
open_hw_target $cable
set dev [unique [get_hw_devices -quiet {*zu47dr*}] ZU47DR]
set_property PROBES.FILE [file join $project ofdm_5200.ltx] $dev
refresh_hw_device $dev
set ila [unique [get_hw_ilas -of_objects $dev] ILA]
proc bus {ila basename msb physical} {
    set alias [format {%s[%d:0]} $basename $msb]
    foreach p [get_hw_probes -of_objects $ila] {
        set leaf [file tail [get_property NAME $p]]
        if {$leaf eq $basename || $leaf eq $alias} {return $p}
    }
    return [create_hw_probe -map $physical $alias $ila]
}
set samples [bus $ila ofdm_probe_samples 255 {probe0[255:0]}]
set flags [bus $ila ofdm_probe_flags 25 {probe1[25:0]}]
set_property DISPLAY_RADIX HEX [list $samples $flags]
# Each ILA beat contains four consecutive complex ADC samples. Lane 0 gives
# an easy time trace in the GUI. The original 256-bit probe retains all lanes.
foreach {name mapping} {
    {rx_i0[15:0]} {probe0[15:0]}
    {rx_q0[15:0]} {probe0[79:64]}
    rx_frame_done {probe1[14]}
    rx_crc_ok {probe1[15]}
} {
    set named {}
    foreach prob [get_hw_probes -of_objects $ila] {
        if {[file tail [get_property NAME $prob]] eq $name} {set named $prob; break}
    }
    if {![llength $named]} {set named [create_hw_probe -map $mapping $name $ila]}
}
proc save_snapshot {ila out name} {
    set data [upload_hw_ila_data $ila]
    write_hw_ila_data -csv_file [file join $out ${name}.csv] $data
    write_hw_ila_data [file join $out ${name}.ila] $data
}

set_property CONTROL.TRIGGER_POSITION 512 $ila
run_hw_ila -trigger_now $ila
wait_on_hw_ila -timeout 0.5 $ila
if {[lindex $argv 1] eq "off"} {
    save_snapshot $ila $out rx_off
    close_hw_target $cable
    disconnect_hw_server
    close_hw_manager
    puts "P047 TX OFF CAPTURE SAVED"
    exit
}
save_snapshot $ila $out rx
set mask [format {eq26'b%s11%s} [string repeat X 10] [string repeat X 14]]
set_property TRIGGER_COMPARE_VALUE $mask $flags
run_hw_ila $ila
wait_on_hw_ila -timeout 0.5 $ila
save_snapshot $ila $out pl_bytes
close_hw_target $cable
disconnect_hw_server
close_hw_manager
puts "P047 OFDM CAPTURES SAVED"
