# Generate the three independent four-lane 10GBASE-R PCS/PMA instances used
# by stage1_single_board_physical_top.
#
# Usage:
#   vivado -mode batch -source scripts/create_single_board_ips.tcl

set root [file normalize [file join [file dirname [info script]] ..]]
set outdir [file join $root ip_single_board]
file mkdir $outdir
file mkdir [file join $outdir ip]

create_project ipgen_single_board [file join $outdir ipgen] \
  -part xcvu29p-fsga2577-2L-e -force

proc make_pcs {outdir module_name gt_column quad_y first_channel_y} {
  create_ip -name ethernet_1_10_25g -vendor xilinx.com -library ip -version 2.6 \
    -module_name $module_name -dir [file join $outdir ip]
  set ip [get_ips $module_name]
  set group_name "Quad_X${gt_column}Y${quad_y}"
  set lane0 "X${gt_column}Y${first_channel_y}"
  set lane1 "X${gt_column}Y[expr {$first_channel_y+1}]"
  set lane2 "X${gt_column}Y[expr {$first_channel_y+2}]"
  set lane3 "X${gt_column}Y[expr {$first_channel_y+3}]"
  set_property -dict [list \
    CONFIG.CORE {Ethernet PCS/PMA 32-bit} \
    CONFIG.NUM_OF_CORES {4} CONFIG.LINE_RATE {10} CONFIG.BASE_R_KR {BASE-R} \
    CONFIG.DATA_PATH_INTERFACE {MII} CONFIG.XGMII_INTERFACE {1} \
    CONFIG.CLOCKING {Asynchronous} CONFIG.GT_TYPE {GTY} \
    CONFIG.GT_REF_CLK_FREQ {156.25} CONFIG.GT_GROUP_SELECT $group_name \
    CONFIG.GT_LOCATION {1} CONFIG.LANE1_GT_LOC $lane0 \
    CONFIG.LANE2_GT_LOC $lane1 CONFIG.LANE3_GT_LOC $lane2 \
    CONFIG.LANE4_GT_LOC $lane3 CONFIG.INCLUDE_AXI4_INTERFACE {1} \
    CONFIG.INCLUDE_SHARED_LOGIC {1} CONFIG.INCLUDE_STATISTICS_COUNTERS {1} \
    CONFIG.INCLUDE_USER_FIFO {0} CONFIG.RUNTIME_SWITCH {1G / 10G} \
    CONFIG.GT_DRP_CLK {50.00}] $ip
  validate_ip $ip
  generate_target all $ip
  synth_ip $ip
  report_property $ip -file [file join $outdir ${module_name}_properties.rpt]
  puts "SINGLE_BOARD_IP_OK module=$module_name group=$group_name lanes=$lane0,$lane1,$lane2,$lane3"
}

# Quad124 = X0Y0..3, Quad126 = X0Y8..11, Quad224 = X1Y0..3.
make_pcs $outdir pcs10g_ext_quad124          0 0 0
make_pcs $outdir pcs10g_fabric_s_quad126    0 2 8
make_pcs $outdir pcs10g_fabric_x_quad224    1 0 0

close_project
puts "CREATE_SINGLE_BOARD_IPS_OK out=$outdir"
