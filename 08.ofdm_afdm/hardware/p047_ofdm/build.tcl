# Run in batch. "check" validates the design; "sim" runs the OFDM loopback.
# "sim-build" also runs the loopback before the full build.
cd [file dirname [file normalize [info script]]]
set projects [glob -nocomplain *.xpr]
if {[llength $projects] != 1} {error "Expected one Vivado project in [pwd]"}
set project_name [file rootname [lindex $projects 0]]
set product [expr {$project_name eq "PZ_RF47DR" ? "p047_ofdm" : $project_name}]
foreach input {ofdm_tx.mem ofdm_expected.mem p047_ofdm_replay.v p047_ofdm_rx.v tb_p047_ofdm_rx.sv} {
    if {![file isfile $input]} {error "Missing project input $input"}
}
open_project [lindex $projects 0]
set_property AUTO_INCREMENTAL_CHECKPOINT 0 [get_runs synth_1]
set_property INCREMENTAL_CHECKPOINT {} [get_runs synth_1]
foreach source {p047_ofdm_replay.v p047_ofdm_rx.v ofdm_tx.mem} {
    if {[llength [get_files -quiet $source]] == 0} {
        add_files -norecurse $source
    }
}
set_property file_type {Memory Initialization Files} [get_files ofdm_tx.mem]
set_property top rfsoc_top [get_filesets sources_1]
update_compile_order -fileset sources_1
foreach source {tb_p047_ofdm_rx.sv ofdm_expected.mem} {
    if {![llength [get_files -quiet -of_objects [get_filesets sim_1] $source]]} {
        add_files -fileset sim_1 -norecurse $source
    }
}
set_property file_type {Memory Initialization Files} [get_files ofdm_expected.mem]
set_property top tb_p047_ofdm_rx [get_filesets sim_1]
set_property xsim.simulate.runtime all [get_filesets sim_1]
update_compile_order -fileset sim_1

set bd [get_files system.bd]
if {![can_resolve_reference up_axi]} {
    error "Vivado cannot resolve the up_axi module reference in system.bd"
}
open_bd_design $bd
if {[file exists rf_defaults.tcl]} {source rf_defaults.tcl}
validate_bd_design
close_bd_design [current_bd_design]
puts "P047 OFDM PROJECT CHECK PASSED"
set action [lindex $argv 0]
if {$action eq "check"} {
    close_project
    exit
}
if {$action in {sim sim-build}} {
    launch_simulation -simset sim_1 -mode behavioral
    close_sim
    set logpath [file join ${project_name}.sim sim_1 behav xsim simulate.log]
    set handle [open $logpath r]
    set trace [read $handle]
    close $handle
    if {[string first "P047 OFDM PL RX PASS" $trace] < 0} {
        error "OFDM loopback failed. Inspect $logpath"
    }
    if {$action eq "sim"} {
        close_project
        exit
    }
}

reset_run synth_1
launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    error "Synthesis did not finish. Inspect ${project_name}.runs/synth_1/runme.log."
}
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "Implementation did not finish. Inspect ${project_name}.runs/impl_1/runme.log."
}
open_run impl_1
report_timing_summary -file ofdm_timing.rpt
foreach delay {max min} {
    set worst [get_timing_paths -delay_type $delay -max_paths 1]
    if {![llength $worst] || [get_property SLACK $worst] < 0.0} {
        error "The routed design did not meet $delay timing. Inspect ofdm_timing.rpt."
    }
}
write_debug_probes -force ${product}.ltx
file copy -force [file join [get_property DIRECTORY [get_runs impl_1]] rfsoc_top.bit] ${product}.bit
write_hw_platform -fixed -include_bit -force -file ${product}.xsa
puts "P047 OFDM BUILD COMPLETE: $product"
close_project
