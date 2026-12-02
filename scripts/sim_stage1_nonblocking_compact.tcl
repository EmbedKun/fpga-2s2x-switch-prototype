set root [file normalize [file join [file dirname [info script]] ..]]
set core [file join $root rtl core]
set fabric [file join $root rtl fabric]
set board [file join $root rtl board]
set sources [list [file join $core fabric_pkg.sv]]
foreach f [glob -nocomplain [file join $core *.sv]] {
  if {[file tail $f] ne "fabric_pkg.sv"} {lappend sources $f}
}
lappend sources [file join $fabric fabric_link_encap.sv] [file join $fabric fabric_link_decap.sv]
lappend sources [file join $fabric ws22_s_partition.sv] [file join $fabric ws22_x_partition.sv]
lappend sources [file join $board xgmii32_to_fabric_async.sv]
lappend sources [file join $board fabric_to_xgmii32_async.sv]
lappend sources [file join $board fabric_xgmii_link.sv]
lappend sources [file join $root tb tb_stage1_nonblocking.sv]
exec xvlog -sv -L xpm {*}$sources $::env(XILINX_VIVADO)/data/verilog/src/glbl.v
foreach top {tb_stage1_nonblocking_external_4x10g} {
  set snap ${top}_sim
  exec xelab $top glbl -L xpm -s $snap
  puts "COMPACT_CASE $top"
  puts [exec xsim $snap -runall]
}
