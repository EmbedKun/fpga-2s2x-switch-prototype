# Build the one-FPGA, externally looped 2S+2X Stage-1 image.
#
# Usage:
#   vivado -mode batch -source scripts/build_single_board_physical.tcl
#   vivado -mode batch -source scripts/build_single_board_physical.tcl \
#     -tclargs synth 0
#
# argv[0]: impl (default) or synth
# argv[1]: 1 (default) to insert the compact diagnostic ILA, 0 to omit it
# argv[2]: output directory name (default build_single_board_physical)
# argv[3]: 1 selects 4x25G internal S-X speedup; default 0 keeps 4x10G

set root [file normalize [file join [file dirname [info script]] ..]]
set core_rtl [file join $root rtl core]
set fabric_rtl [file join $root rtl fabric]
set board_rtl [file join $root rtl board]

set mode [lindex $argv 0]
if {$mode eq ""} {set mode impl}
if {$mode ni {synth impl}} {error "mode must be synth or impl, got '$mode'"}
set enable_ila [lindex $argv 1]
if {$enable_ila eq ""} {set enable_ila 1}
if {$enable_ila ni {0 1}} {error "enable_ila must be 0 or 1"}
set out_name [lindex $argv 2]
if {$out_name eq ""} {set out_name build_single_board_physical}
set speedup25 [lindex $argv 3]
if {$speedup25 eq ""} {set speedup25 0}
if {$speedup25 ni {0 1}} {error "speedup25 must be 0 or 1"}

set out [file join $root $out_name]
file mkdir $out
create_project stage1_single_board_physical [file join $out project] \
  -part xcvu29p-fsga2577-2L-e -force
set_property target_language Verilog [current_project]
set_property include_dirs [list $board_rtl] [current_fileset]
if {$speedup25} {
  set_property verilog_define {INTERNAL_25G_SPEEDUP} [current_fileset]
}
puts "STAGE1_BUILD_ROOT root=$root"

# Reuse the exact verified datapath modules.  No S/X internal RTL source is
# generated or patched by this script.
read_verilog -sv [file join $core_rtl fabric_pkg.sv]
foreach n {cell_store packet_bank control_fifo credit_return credit_sender credit_window esc_scheduler pfc_controller stream_arbiter spray_selector s_ingress s_egress} {
  read_verilog -sv [file join $core_rtl ${n}.sv]
}
read_verilog -sv [file join $core_rtl x_die.sv]
if {$speedup25} {
  read_verilog -sv [file join $fabric_rtl fabric_link_compact8_encap.sv]
  read_verilog -sv [file join $fabric_rtl fabric_link_compact8_decap.sv]
} else {
  read_verilog -sv [file join $fabric_rtl fabric_link_encap.sv]
  read_verilog -sv [file join $fabric_rtl fabric_link_decap.sv]
}
read_verilog -sv [file join $fabric_rtl ws22_s_partition.sv]
read_verilog -sv [file join $fabric_rtl ws22_x_partition.sv]
read_verilog -sv [file join $board_rtl xpm_fifo_async_compat.sv]
read_verilog -sv [file join $board_rtl xgmii32_to_fabric_async.sv]
read_verilog -sv [file join $board_rtl fabric_to_xgmii32_async.sv]
if {$speedup25} {
  read_verilog -sv [file join $board_rtl fabric_to_axis64_async.sv]
  read_verilog -sv [file join $board_rtl axis64_to_fabric_raw_async.sv]
  read_verilog -sv [file join $board_rtl fabric_axis64_link.sv]
} else {
  read_verilog -sv [file join $board_rtl fabric_xgmii_link.sv]
}
read_verilog [file join $board_rtl eth10g_lane0_syncer_level.v]
set xilinx_user_if [file join $root third_party xilinx eth10g_lane0_axi4_lite_user_if.v]
if {![file exists $xilinx_user_if]} {
  error "missing Xilinx-generated $xilinx_user_if; see third_party/xilinx/README.md"
}
read_verilog $xilinx_user_if
if {$speedup25} {
  read_verilog -sv [file join $board_rtl pcs_ext_quad124_shell_only.sv]
  read_verilog -sv [file join $board_rtl pcs25g_single_board_shells.sv]
} else {
  read_verilog -sv [file join $board_rtl pcs_single_board_shells.sv]
}
read_verilog -sv [file join $board_rtl stage1_single_board_physical_top.sv]

set ip_root [file join $root ip_single_board ip]
if {$speedup25} {
  set ip25_root [file join $root ip_speedup25g ip]
  set ip_files [list \
    [file join $ip_root pcs10g_ext_quad124 pcs10g_ext_quad124.xci] \
    [file join $ip25_root mac25g_fabric_s_quad126 mac25g_fabric_s_quad126.xci] \
    [file join $ip25_root mac25g_fabric_x_quad224 mac25g_fabric_x_quad224.xci]]
} else {
  set ip_files [list \
    [file join $ip_root pcs10g_ext_quad124 pcs10g_ext_quad124.xci] \
    [file join $ip_root pcs10g_fabric_s_quad126 pcs10g_fabric_s_quad126.xci] \
    [file join $ip_root pcs10g_fabric_x_quad224 pcs10g_fabric_x_quad224.xci]]
}
foreach ip_file $ip_files {
  if {![file exists $ip_file]} {
    error "missing $ip_file; run scripts/create_single_board_ips.tcl first"
  }
  read_ip $ip_file
  if {$speedup25 && [string match "*ip_speedup25g*" $ip_file]} {
    # The 25G generator emits complete HDL but no OOC DCP.  Compile it in the
    # parent design so the mixed-rate clocking and GT locations are visible.
    set_property generate_synth_checkpoint false [get_files $ip_file]
  }
}

set fifo_ip_root [file join $root ip_fifo_compat project fifo_compat_gen.srcs sources_1 ip]
foreach fifo_name {fifo144x1024 fifo144x2048 fifo144x4096 fifo144x8192 fifo149x512 fifo149x2048} {
  set fifo_file [file join $fifo_ip_root $fifo_name ${fifo_name}.xci]
  if {![file exists $fifo_file]} {
    error "missing $fifo_file; run scripts/create_fifo_compat_ips.tcl first"
  }
  read_ip $fifo_file
  # The FIFO Generator's native asynchronous interface disables its clock
  # frequency GUI parameters and otherwise supplies a generic 10-ns OOC XDC.
  # Synthesize it in the parent design so the real 322.265625/100-MHz clocks
  # constrain the pointer and FWFT logic instead of accepting that placeholder.
  set_property generate_synth_checkpoint false [get_files $fifo_file]
}
if {$speedup25} {
  set fifo25_ip_root [file join $root ip_fifo25_compat project fifo25_compat_gen.srcs sources_1 ip]
  foreach fifo_name {fifo434x1024 fifo289x512} {
    set fifo_file [file join $fifo25_ip_root $fifo_name ${fifo_name}.xci]
    if {![file exists $fifo_file]} {
      error "missing $fifo_file; run scripts/create_fifo25_compat_ips.tcl first"
    }
    read_ip $fifo_file
    set_property generate_synth_checkpoint false [get_files $fifo_file]
  }
}

read_xdc [file join $root constraints stage1_single_board_physical.xdc]
if {$speedup25} {
  read_xdc [file join $root constraints pcs_mixed_10g25g_timing.xdc]
} else {
  read_xdc [file join $root constraints pcs10g_physical_timing.xdc]
}
read_xdc [file join $root constraints physical_reset_timing.xdc]
update_compile_order -fileset sources_1

synth_design -top stage1_single_board_physical_top \
  -part xcvu29p-fsga2577-2L-e -flatten_hierarchy rebuilt

# Fail fast if a wrong IP location or an accidental duplicate/missing PCS was
# selected.  The expected set is the physical Quad124 + Quad126 + Quad224 set.
set gt_channels [get_cells -quiet -hierarchical -filter {REF_NAME == GTYE4_CHANNEL}]
if {[llength $gt_channels] != 12} {
  error "expected 12 GTYE4_CHANNEL primitives (three quads), found [llength $gt_channels]"
}
set actual_gt_locs {}
foreach gt $gt_channels {lappend actual_gt_locs [get_property LOC $gt]}
set actual_gt_locs [lsort -unique $actual_gt_locs]
set expected_gt_locs [lsort [list \
  GTYE4_CHANNEL_X0Y0 GTYE4_CHANNEL_X0Y1 GTYE4_CHANNEL_X0Y2 GTYE4_CHANNEL_X0Y3 \
  GTYE4_CHANNEL_X0Y8 GTYE4_CHANNEL_X0Y9 GTYE4_CHANNEL_X0Y10 GTYE4_CHANNEL_X0Y11 \
  GTYE4_CHANNEL_X1Y0 GTYE4_CHANNEL_X1Y1 GTYE4_CHANNEL_X1Y2 GTYE4_CHANNEL_X1Y3]]
if {$actual_gt_locs ne $expected_gt_locs} {
  error "GT location mismatch: expected=$expected_gt_locs actual=$actual_gt_locs"
}
puts "SINGLE_BOARD_GT_LOCATIONS_OK $actual_gt_locs"

# Each generated 10G PCS/GT IP already carries its own channel-specific clock
# mux case analysis.  Do not layer the old Quad125 wildcard XDC over it: that
# file selected a different RXOUTCLK mux and referenced hierarchies absent from
# this three-quad image.  Validate the primitive values instead.
set tx_progdiv_values [lsort -unique [get_property TX_PROGDIV_CFG $gt_channels]]
set rx_progdiv_values [lsort -unique [get_property RX_PROGDIV_CFG $gt_channels]]
if {!$speedup25 && ($tx_progdiv_values ne "16.500" || $rx_progdiv_values ne "16.500")} {
  error "10G GT PROGDIV mismatch tx=$tx_progdiv_values rx=$rx_progdiv_values"
}
puts "SINGLE_BOARD_GT_PROGDIV speedup25=$speedup25 tx=$tx_progdiv_values rx=$rx_progdiv_values"

# Print the device-database GT association for diagnostics.  It is deliberately
# not used to select packet-buffer SLRs; all three quads report SLR1 here.
foreach {quad site_name} [list \
  Quad124 GTYE4_CHANNEL_X0Y0 \
  Quad126 GTYE4_CHANNEL_X0Y8 \
  Quad224 GTYE4_CHANNEL_X1Y0] {
  set site_obj [get_sites -quiet $site_name]
  set slr_obj [get_slrs -quiet -of_objects $site_obj]
  if {[llength $site_obj] != 1 || [llength $slr_obj] != 1} {
    error "could not resolve $quad site/SLR for $site_name"
  }
  puts "SINGLE_BOARD_QUAD_SLR $quad site=$site_name slr=$slr_obj"
}

set diag_cdc_meta [get_cells -quiet -hierarchical -regexp {.*diag_link_meta_reg.*}]
if {[llength $diag_cdc_meta] != 36} {
  error "combined diagnostic CDC synchronizer width mismatch: expected 36, found [llength $diag_cdc_meta]"
}
set diag_fault_cdc_meta [get_cells -quiet -hierarchical -regexp {.*diag_fabric_fault_meta_reg.*}]
if {[llength $diag_fault_cdc_meta] != 24} {
  error "fabric-fault CDC synchronizer width mismatch: expected 24, found [llength $diag_fault_cdc_meta]"
}

# Keep the packet engines separate, but constrain only the TX FIFO/prefetch
# timing boundary.  Pulling the much larger RX FIFOs into the middle SLR makes
# the 322-MHz PCS receive clocks span several clock regions and can exhaust a
# global-clock track before timing optimization even starts.  The 25G AXI64
# fabric adapter has no 149-bit fabric prefetch bank, so only the 600 external
# 10G prefetch flops are expected in that build.
set tx_prefetch_min [expr {$speedup25 ? 500 : 1200}]
source [file join $root constraints floorplan_single_board_physical_tx_prefetch.tcl]

write_checkpoint -force [file join $out post_synth.dcp]
report_utilization -hierarchical -file [file join $out utilization_synth.rpt]
report_utilization -pblocks pblock_s_partition -file [file join $out utilization_s_pblock_synth.rpt]
report_utilization -pblocks pblock_x0 -file [file join $out utilization_x0_pblock_synth.rpt]
report_utilization -pblocks pblock_x1 -file [file join $out utilization_x1_pblock_synth.rpt]
report_utilization -pblocks pblock_tx_prefetch -file [file join $out utilization_tx_prefetch_pblock_synth.rpt]

if {$mode eq "synth"} {
  puts "BUILD_SINGLE_BOARD_SYNTH_OK gt_locs=$actual_gt_locs"
  close_project
  exit 0
}

if {$enable_ila} {
  set groups [list \
    [list status {^diag_status\[[0-9]+\]$} 46] \
    [list s_scan_tag {^diag_s_scan_tag_packed\[[0-9]+\]$} 12] \
    [list s_scan_data {^diag_s_scan_data_packed\[[0-9]+\]$} 64] \
    [list x_scan_tag {^diag_x_scan_tag_packed\[[0-9]+\]$} 12] \
    [list x_scan_data {^diag_x_scan_data_packed\[[0-9]+\]$} 64] \
    [list path_scan_tag {^diag_path_scan_tag_packed\[[0-9]+\]$} 6] \
    [list path_scan_data {^diag_path_scan_data_packed\[[0-9]+\]$} 32] \
    [list fabric_faults {^diag_fabric_faults\[[0-9]+\]$} 24]]
  create_debug_core u_ila_single_board ila
  set_property C_DATA_DEPTH 1024 [get_debug_cores u_ila_single_board]
  set_property C_ADV_TRIGGER false [get_debug_cores u_ila_single_board]
  set_property C_INPUT_PIPE_STAGES 1 [get_debug_cores u_ila_single_board]
  set_property C_EN_STRG_QUAL false [get_debug_cores u_ila_single_board]
  set clk_nets [get_nets -quiet core_clk]
  if {[llength $clk_nets] != 1} {
    error "expected one core_clk net, found [llength $clk_nets]"
  }
  connect_debug_port u_ila_single_board/clk $clk_nets
  set probe_index 0
  foreach group $groups {
    set label [lindex $group 0]
    set expr [lindex $group 1]
    set expected [lindex $group 2]
    set nets [lsort -dictionary [get_nets -quiet -hierarchical -regexp $expr]]
    if {[llength $nets] != $expected} {
      error "diagnostic $label width mismatch: expected $expected found [llength $nets]"
    }
    set_property MARK_DEBUG true $nets
    if {$probe_index > 0} {create_debug_port u_ila_single_board probe}
    set port [get_debug_ports u_ila_single_board/probe${probe_index}]
    set_property port_width [llength $nets] $port
    connect_debug_port $port $nets
    incr probe_index
  }
}

opt_design
place_design -directive ExtraNetDelay_high
phys_opt_design -directive AggressiveExplore
route_design -directive AggressiveExplore
phys_opt_design -directive AggressiveExplore

report_timing_summary -delay_type min_max -max_paths 200 -nworst 20 \
  -file [file join $out timing_summary.rpt]
report_route_status -file [file join $out route_status.rpt]
report_utilization -hierarchical -file [file join $out utilization.rpt]
report_utilization -pblocks pblock_s_partition -file [file join $out utilization_s_pblock.rpt]
report_utilization -pblocks pblock_x0 -file [file join $out utilization_x0_pblock.rpt]
report_utilization -pblocks pblock_x1 -file [file join $out utilization_x1_pblock.rpt]
report_utilization -pblocks pblock_tx_prefetch -file [file join $out utilization_tx_prefetch_pblock.rpt]
report_clock_utilization -file [file join $out clock_utilization.rpt]
report_drc -file [file join $out drc.rpt]
write_checkpoint -force [file join $out routed.dcp]

set worst_setup [get_timing_paths -quiet -delay_type max -max_paths 1 -nworst 1]
set worst_hold [get_timing_paths -quiet -delay_type min -max_paths 1 -nworst 1]
if {![llength $worst_setup] || ![llength $worst_hold]} {error "no routed timing paths"}
set wns [get_property SLACK [lindex $worst_setup 0]]
set whs [get_property SLACK [lindex $worst_hold 0]]
puts "SINGLE_BOARD_TIMING WNS=$wns WHS=$whs"
if {$wns < 0.0 || $whs < 0.0} {
  error "single-board timing failed WNS=$wns WHS=$whs; bitstream not emitted"
}

write_bitstream -force [file join $out stage1_single_board_physical.bit]
if {$enable_ila} {
  write_debug_probes -force [file join $out stage1_single_board_physical.ltx]
}
puts "BUILD_SINGLE_BOARD_PHYSICAL_OK WNS=$wns WHS=$whs ILA=$enable_ila"
close_project

