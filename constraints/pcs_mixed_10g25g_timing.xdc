# Mixed-rate image: only the ALPS-facing Quad124 remains 10G XGMII.  The two
# internal quads use their generated 25G MAC/PCS constraints and must not be
# overwritten by the former all-channel 10G PROGDIV setting.
set ws22_ext10_gt [get_cells -quiet -hierarchical -filter {REF_NAME == GTYE4_CHANNEL && NAME =~ *u_pcs_ext_quad124*}]
set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *RXOUTCLKSEL[2]} -of_objects $ws22_ext10_gt]
set_case_analysis 0 [get_pins -quiet -filter {REF_PIN_NAME =~ *RXOUTCLKSEL[1]} -of_objects $ws22_ext10_gt]
set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *RXOUTCLKSEL[0]} -of_objects $ws22_ext10_gt]
set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *TXOUTCLKSEL[2]} -of_objects $ws22_ext10_gt]
set_case_analysis 0 [get_pins -quiet -filter {REF_PIN_NAME =~ *TXOUTCLKSEL[1]} -of_objects $ws22_ext10_gt]
set_case_analysis 1 [get_pins -quiet -filter {REF_PIN_NAME =~ *TXOUTCLKSEL[0]} -of_objects $ws22_ext10_gt]
set_property TX_PROGDIV_CFG 16.5 $ws22_ext10_gt
set_property RX_PROGDIV_CFG 16.5 $ws22_ext10_gt

set ws22_pcs_status_meta_regs [get_cells -quiet -hierarchical -regexp {u_pcs_.*/g_axi(25)?\[[0-3]\]\.init/i_eth10g_lane0_(gpcs_resetdone|stat_rx_aligned)_syncer_level/meta_reg\[0\]}]
set_false_path -to [get_pins -quiet -of_objects $ws22_pcs_status_meta_regs -filter {REF_PIN_NAME == D}]
