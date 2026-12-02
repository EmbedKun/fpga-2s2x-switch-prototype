# reset is asserted asynchronously from the 50-MHz POR counter and released
# through domain-local reset synchronizers.  Timing rc's clock-to-Q as normal
# synchronous data into every asynchronous CLR/PRE pin creates false setup
# failures across the 100-MHz and PCS recovered-clock domains.
set ws22_physical_por_regs [get_cells -quiet -hierarchical -regexp {.*rc_reg\[[0-9]+\]}]
# XDC constraint files are parsed by a restricted command interpreter in
# Vivado 2020.2; Tcl control-flow commands such as `if` produce 20-1307.
# The build script/report verifies the resolved timing paths separately.
set_false_path -from [get_pins -quiet -of_objects $ws22_physical_por_regs -filter {REF_PIN_NAME == C}]

# Diagnostic link indications cross from four independent PCS recovered-clock
# domains into a conventional two-flop core_clk synchronizer.  Cut only the
# asynchronous source-to-meta stage; meta-to-sync and every diagnostic counter
# path remain fully timed.
set ws22_diag_link_meta_regs [get_cells -quiet -hierarchical -regexp {.*diag_link_meta_reg.*}]
set_false_path -to [get_pins -quiet -of_objects $ws22_diag_link_meta_regs -filter {REF_PIN_NAME == D}]

# The sticky adapter fault flags likewise originate in independent PCS RX/TX
# user-clock domains.  Cut only their asynchronous source -> first synchronizer
# stage; the second stage and the ILA-facing nets remain timed by core_clk.
set ws22_diag_fault_meta_regs [get_cells -quiet -hierarchical -regexp {.*diag_fabric_fault_meta_reg.*}]
set_false_path -to [get_pins -quiet -of_objects $ws22_diag_fault_meta_regs -filter {REF_PIN_NAME == D}]

