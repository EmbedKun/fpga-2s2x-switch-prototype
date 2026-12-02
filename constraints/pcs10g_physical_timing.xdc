# Board-level supplement for the three 10G PCS/GT quads.
#
# The generated IP carries channel-specific clocks and CDC constraints, but its
# synthesized GT primitives fall back to TX/RX_PROGDIV_CFG=16/0 in this parent
# image.  The previously verified Quad125 image required 16.5 for both sides at
# 10.3125 Gb/s.  Keep only the two effective parts of that old wildcard XDC;
# all stale hierarchy-specific set_max_delay constraints are intentionally
# excluded.

set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *RXOUTCLKSEL[2]} -of_objects [get_cells -quiet -hierarchical -filter {NAME =~ *gen_gtwizard_gt*.gen_channel*}]]
set_case_analysis 0 [get_pins -quiet -filter {REF_PIN_NAME =~ *RXOUTCLKSEL[1]} -of_objects [get_cells -quiet -hierarchical -filter {NAME =~ *gen_gtwizard_gt*.gen_channel*}]]
set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *RXOUTCLKSEL[0]} -of_objects [get_cells -quiet -hierarchical -filter {NAME =~ *gen_gtwizard_gt*.gen_channel*}]]

set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *TXOUTCLKSEL[2]} -of_objects [get_cells -quiet -hierarchical -filter {NAME =~ *gen_gtwizard_gt*.gen_channel*}]]
set_case_analysis 0 [get_pins -quiet -filter {REF_PIN_NAME =~ *TXOUTCLKSEL[1]} -of_objects [get_cells -quiet -hierarchical -filter {NAME =~ *gen_gtwizard_gt*.gen_channel*}]]
set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *TXOUTCLKSEL[0]} -of_objects [get_cells -quiet -hierarchical -filter {NAME =~ *gen_gtwizard_gt*.gen_channel*}]]

set_property TX_PROGDIV_CFG 16.5 [get_cells -quiet -hierarchical -filter {REF_NAME == GTYE4_CHANNEL}]
set_property RX_PROGDIV_CFG 16.5 [get_cells -quiet -hierarchical -filter {REF_NAME == GTYE4_CHANNEL}]

# The board shell samples two PCS status indications per lane in dclk through
# an explicit two-flop synchronizer.  These are genuinely asynchronous status
# levels: timing the PCS source directly to the first metastability-catching
# register creates sub-cycle setup/hold requirements between unrelated clocks.
# Cut only the asynchronous input -> meta stage.  The meta -> sync stage stays
# timed and both registers already carry ASYNC_REG in the support RTL.
set ws22_pcs_status_meta_regs [get_cells -quiet -hierarchical -regexp {u_pcs_.*/g_axi\[[0-3]\]\.init/i_eth10g_lane0_(gpcs_resetdone|stat_rx_aligned)_syncer_level/meta_reg\[0\]}]
set_false_path -to [get_pins -quiet -of_objects $ws22_pcs_status_meta_regs -filter {REF_PIN_NAME == D}]
