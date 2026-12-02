# Generate only the two internal four-lane 25G MAC/PCS instances.  The
# external Quad124 IP remains the verified four-lane 10G PCS image.
set root [file normalize [file join [file dirname [info script]] ..]]
set outdir [file join $root ip_speedup25g]
file mkdir $outdir
file mkdir [file join $outdir ip]
create_project ipgen_speedup25g [file join $outdir ipgen] \
  -part xcvu29p-fsga2577-2L-e -force

proc make_mac25 {outdir module_name gt_column quad_y first_channel_y} {
  create_ip -name ethernet_1_10_25g -vendor xilinx.com -library ip -version 2.6 \
    -module_name $module_name -dir [file join $outdir ip]
  set ip [get_ips $module_name]
  set group_name "Quad_X${gt_column}Y${quad_y}"
  set lane0 "X${gt_column}Y${first_channel_y}"
  set lane1 "X${gt_column}Y[expr {$first_channel_y+1}]"
  set lane2 "X${gt_column}Y[expr {$first_channel_y+2}]"
  set lane3 "X${gt_column}Y[expr {$first_channel_y+3}]"
  set_property -dict [list \
    CONFIG.CORE {Ethernet MAC+PCS/PMA 64-bit} \
    CONFIG.NUM_OF_CORES {4} CONFIG.LINE_RATE {25} CONFIG.BASE_R_KR {BASE-R} \
    CONFIG.DATA_PATH_INTERFACE {AXI Stream} CONFIG.CLOCKING {Asynchronous} \
    CONFIG.GT_TYPE {GTY} CONFIG.GT_REF_CLK_FREQ {156.25} \
    CONFIG.GT_GROUP_SELECT $group_name CONFIG.GT_LOCATION {1} \
    CONFIG.LANE1_GT_LOC $lane0 CONFIG.LANE2_GT_LOC $lane1 \
    CONFIG.LANE3_GT_LOC $lane2 CONFIG.LANE4_GT_LOC $lane3 \
    CONFIG.INCLUDE_AXI4_INTERFACE {1} CONFIG.INCLUDE_SHARED_LOGIC {1} \
    CONFIG.INCLUDE_STATISTICS_COUNTERS {1} CONFIG.INCLUDE_USER_FIFO {0} \
    CONFIG.RUNTIME_SWITCH {1G / 10G / 25G} CONFIG.GT_DRP_CLK {50.00}] $ip
  validate_ip $ip
  generate_target all $ip
  report_property $ip -file [file join $outdir ${module_name}_properties.rpt]
  puts "INTERNAL_25G_IP_OK module=$module_name lanes=$lane0,$lane1,$lane2,$lane3"
}

make_mac25 $outdir mac25g_fabric_s_quad126 0 2 8
make_mac25 $outdir mac25g_fabric_x_quad224 1 0 0
close_project
puts "CREATE_INTERNAL_25G_IPS_OK out=$outdir"
