# Board system clock: 200 MHz LVDS.
set_property PACKAGE_PIN N17 [get_ports clk_in_p]
set_property PACKAGE_PIN M17 [get_ports clk_in_n]
set_property IOSTANDARD LVDS [get_ports {clk_in_p clk_in_n}]
create_clock -name board_200m -period 5.000 [get_ports clk_in_p]

# ALPS-facing Quad124, GTY column X0, quad Y0.
# B124_REFCLK0_P/N from the verified Quad124 image.
set_property PACKAGE_PIN AT39 [get_ports ext_refclk_p]
set_property PACKAGE_PIN AT40 [get_ports ext_refclk_n]
create_clock -name ext_refclk -period 6.400 [get_ports ext_refclk_p]

# S-side fabric Quad126, GTY column X0, quad Y2.
# B126_REFCLK0_P/N from the verified two-board physical image.
set_property PACKAGE_PIN AM39 [get_ports s_fab_refclk_p]
set_property PACKAGE_PIN AM40 [get_ports s_fab_refclk_n]
create_clock -name s_fab_refclk -period 6.400 [get_ports s_fab_refclk_p]

# X-side fabric Quad224, GTY column X1, quad Y0.
# Schematic page 13: B224_REFCLK0_P/N = AT13/AT12.  REFCLK1 on
# AR11/AR10 is intentionally unused.
set_property PACKAGE_PIN AT13 [get_ports x_fab_refclk_p]
set_property PACKAGE_PIN AT12 [get_ports x_fab_refclk_n]
create_clock -name x_fab_refclk -period 6.400 [get_ports x_fab_refclk_p]

# Every PCS has asynchronous TX/RX user clocks and explicit CDC FIFOs at the
# packet boundary.  Do not time unrelated GT reference clocks against the
# common 100-MHz core clock or against one another.
set_clock_groups -asynchronous \
  -group [get_clocks board_200m] \
  -group [get_clocks ext_refclk] \
  -group [get_clocks s_fab_refclk] \
  -group [get_clocks x_fab_refclk]

