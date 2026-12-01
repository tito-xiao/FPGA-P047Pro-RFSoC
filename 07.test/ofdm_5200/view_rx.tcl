# Offline view of the CRC-triggered ADC capture. No hardware connection needed.
set p047_view_dir [file dirname [file normalize [info script]]]
open_hw_manager -quiet
set p047_rx_capture [read_hw_ila_data [file join $p047_view_dir pl_bytes.ila]]
display_hw_ila_data -wcfg [file join $p047_view_dir rx_iq.wcfg] $p047_rx_capture
puts "P047 RX VIEW OPEN: ADC I/Q lane 0 and frame_done / CRC at sample 512."
