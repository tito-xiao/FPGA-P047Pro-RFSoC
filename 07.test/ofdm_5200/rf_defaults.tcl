# Vivado 2023.1 RFDC NCO defaults are expressed in GHz; PLL references in MHz.
set product ofdm_5200
set rf [get_bd_cells usp_rf_data_converter_0]
set wiz [get_bd_cells clk_wiz_0]
set profile [list CONFIG.DAC_Nyquist10 1 CONFIG.DAC_NCO_Freq10 -0.69824 \
                  CONFIG.ADC_Nyquist10 0 CONFIG.ADC_NCO_Freq10 -0.2848]
foreach tile {0 1 2 3} {
    lappend profile CONFIG.DAC${tile}_Sampling_Rate 5.89824 CONFIG.DAC${tile}_Outclk_Freq 184.320
    if {$tile == 2} {
        lappend profile CONFIG.DAC2_PLL_Enable true CONFIG.DAC2_Refclk_Freq 245.760 CONFIG.DAC2_Clock_Dist 2
    } else {
        lappend profile CONFIG.DAC${tile}_Clock_Source 6 CONFIG.DAC${tile}_Refclk_Freq 5898.240
    }
    foreach block {0 2} {
        lappend profile CONFIG.DAC_Interpolation_Mode${tile}${block} 24 CONFIG.ADC_Decimation_Mode${tile}${block} 20
    }
}
set clock_profile [list CONFIG.PRIM_IN_FREQ 184.320 CONFIG.CLKOUT1_REQUESTED_OUT_FREQ 61.440 \
                        CONFIG.CLKOUT2_REQUESTED_OUT_FREQ 61.440]
foreach {cell values} [list $rf $profile $wiz $clock_profile] {
    set changed 0
    foreach {key value} $values {
        if {[get_property $key $cell] != $value} {set changed 1; break}
    }
    if {$changed} {set_property -dict $values $cell}
}
foreach tile {0 1 2 3} {
    puts "RFCLK tile $tile DAC source=[get_property CONFIG.DAC${tile}_Clock_Source $rf] ref=[get_property CONFIG.DAC${tile}_Refclk_Freq $rf] PLL=[get_property CONFIG.DAC${tile}_PLL_Enable $rf] dist=[get_property CONFIG.DAC${tile}_Clock_Dist $rf]"
}
# The vendor BD explicitly pins the external streaming interfaces to its old clock.
set_property CONFIG.FREQ_HZ 61440000 [get_bd_intf_ports -regexp {[ms][0-3][0-3]_axis}]
set_property CONFIG.FREQ_HZ 61440000 [get_bd_ports data_clk]
validate_bd_design
save_bd_design
foreach {cell values} [list $rf $profile $wiz $clock_profile] {
    foreach {key value} $values {
        set actual [get_property $key $cell]
        if {$actual != $value} {error "5.2 GHz project mismatch: $cell $key is $actual, expected $value"}
    }
}
puts "P047 5200 BD VERIFIED: DAC 5898.24 MS/s IQ x24, ADC 4915.2 MS/s IQ /20, PL 61.44 MHz"
