# Vitis 2023.1, XSCT. Use the hardware export from this design, including its RFDC defaults.
set project [file dirname [file normalize [info script]]]
if {[llength $argv] >= 1} {set project [file normalize [lindex $argv 0]]}
set xsa [file join $project ofdm_5200.xsa]
if {[llength $argv] == 2} {set xsa [file normalize [lindex $argv 1]]}
set ws [file join $project sdk]
setws $ws
if {[file isfile [file join $ws rf52 platform.spr]]} {
    platform read [file join $ws rf52 platform.spr]
    platform active rf52
    platform config -updatehw $xsa
} else {
    platform create -name rf52 -hw $xsa -proc psu_cortexa53_0 -os standalone -arch 64-bit
}
platform generate
set domain [file join $ws rf52 export rf52 sw rf52 standalone_domain]
foreach f {bspinclude/include/xrfdc.h bsplib/lib/libxil.a bsplib/lib/libmetal.a} {
    if {![file isfile [file join $domain $f]]} {error "Missing $domain/$f"}
}
puts "P047 5200 BSP EXPORTED: $domain"
