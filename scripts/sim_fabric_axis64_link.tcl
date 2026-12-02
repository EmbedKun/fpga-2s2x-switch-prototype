set root [file normalize [file join [file dirname [info script]] ..]]
exec xvlog -sv -L xpm \
 [file join $root rtl core fabric_pkg.sv] \
 [file join $root rtl fabric fabric_link_compact8_encap.sv] \
 [file join $root rtl fabric fabric_link_compact8_decap.sv] \
 [file join $root rtl board fabric_to_axis64_async.sv] \
 [file join $root rtl board axis64_to_fabric_raw_async.sv] \
 [file join $root rtl board fabric_axis64_link.sv] \
 [file join $root tb tb_fabric_axis64_link.sv] \
 $::env(XILINX_VIVADO)/data/verilog/src/glbl.v
exec xelab tb_fabric_axis64_link glbl -L xpm -debug typical -s fabric_axis64_sim
puts [exec xsim fabric_axis64_sim -R]
