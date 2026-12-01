# Vivado 2023.1 batch entry; also accepts "create" for project creation alone.
set dir [file dirname [file normalize [info script]]]
cd $dir
set name tone_5200
if {[file exists ${name}.xpr]} {
    open_project ${name}.xpr
} else {
    create_project $name $dir -part xczu47dr-ffve1156-2-i
    set src design
    add_files -norecurse [glob $src/sources_1/new/*.v]
    add_files -fileset constrs_1 -norecurse [glob $src/constrs_1/new/*.xdc]
    add_files -fileset sim_1 -norecurse tb_tone_source.sv
    set_property top rfsoc_top [get_filesets sources_1]
    set_property top tb_tone_source [get_filesets sim_1]
    set_property xsim.simulate.runtime all [get_filesets sim_1]
}
if {![llength [get_files -quiet system.bd]]} {
    set bd_parent ${name}.srcs/sources_1/bd
    file mkdir $bd_parent
    if {![file exists $bd_parent/system]} {file rename design/sources_1/bd/system $bd_parent/system}
    add_files -norecurse $bd_parent/system/system.bd
}
set_property top rfsoc_top [get_filesets sources_1]
set_property top tb_tone_source [get_filesets sim_1]
set_property synth_checkpoint_mode None [get_files system.bd]
update_compile_order -fileset sources_1
if {![can_resolve_reference up_axi]} {error "Vivado cannot resolve the local up_axi RTL"}
open_bd_design [get_files system.bd]
validate_bd_design
set rf [get_bd_cells usp_rf_data_converter_0]
foreach {key value} {DAC1_Sampling_Rate 5.89824 DAC_NCO_Freq10 -0.69824 DAC_Nyquist10 1 DAC_Interpolation_Mode10 24} {
    if {[get_property CONFIG.$key $rf] != $value} {error "Unexpected RFDC setting $key"}
}
generate_target all [get_files system.bd]
close_bd_design [current_bd_design]
if {[lindex $argv 0] eq "create"} {close_project; return}
foreach {run step} {synth_1 synth_design impl_1 write_bitstream} {
    set obj [get_runs $run]
    if {[get_property STATUS $obj] eq "$step Complete!" && ![get_property NEEDS_REFRESH $obj]} {continue}
    reset_run $obj
    launch_runs $obj -to_step $step -jobs 4
    wait_on_run $obj
    if {[get_property STATUS $obj] ne "$step Complete!"} {error "Inspect $run/runme.log for the failed run"}
}
open_run impl_1
report_timing_summary -file timing.rpt
foreach delay {max min} {
    set worst [get_timing_paths -delay_type $delay -max_paths 1]
    if {![llength $worst] || [get_property SLACK $worst] < 0} {error "Check $delay timing in timing.rpt"}
}
file copy -force [file join [get_property DIRECTORY [get_runs impl_1]] rfsoc_top.bit] ${name}.bit
write_hw_platform -fixed -include_bit -force -file ${name}.xsa
puts "TONE 5200 BUILD PASSED"
close_project
