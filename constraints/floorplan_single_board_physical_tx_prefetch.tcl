# Narrow physical floorplan for the one-FPGA physical-link image.
#
# Keep the logical dies in three adjacent SLRs, but constrain only the TX
# async-FIFO BRAMs and their 149-bit prefetch register to SLR1.  The earlier
# broad boundary pblock also pulled every RX FIFO and control register into
# SLR1.  That changed the PCS clock-load footprint and created hard-to-close
# RXGEARBOXSLIP paths.  This is also required when the RX FIFOs grow to 8192
# groups (128 KiB): they must remain placer-owned and local to their individual
# 322-MHz PCS clocks.  The original timing problem only requires the TX FIFO
# BRAM output and fifo_stage register to share an SLR.

set s_roots [get_cells -quiet u_s_partition]
set x0_cells [get_cells -quiet -hierarchical -regexp {^u_x_partition/X\[0\][./].*}]
set x1_cells [get_cells -quiet -hierarchical -regexp {^u_x_partition/X\[1\][./].*}]

set tx_fifo_cells [concat \
  [get_cells -quiet -hierarchical -regexp {^G_EXT_LINK\[[0-3]\]\.u_ext_tx/fifo(/.*)?$}] \
  [get_cells -quiet -hierarchical -regexp {^G_(S|X)_FABRIC_LINK\[[0-3]\]\.u_link/tx/fifo(/.*)?$}]]
set tx_prefetch_cells [concat \
  [get_cells -quiet -hierarchical -regexp {^G_EXT_LINK\[[0-3]\]\.u_ext_tx/fifo_stage_reg(\[[0-9]+\])?$}] \
  [get_cells -quiet -hierarchical -regexp {^G_EXT_LINK\[[0-3]\]\.u_ext_tx/fifo_stage_valid_reg$}] \
  [get_cells -quiet -hierarchical -regexp {^G_(S|X)_FABRIC_LINK\[[0-3]\]\.u_link/tx/fifo_stage_reg(\[[0-9]+\])?$}] \
  [get_cells -quiet -hierarchical -regexp {^G_(S|X)_FABRIC_LINK\[[0-3]\]\.u_link/tx/fifo_stage_valid_reg$}]]
set tx_timing_cells [concat $tx_fifo_cells $tx_prefetch_cells]

if {[llength $s_roots] != 1} {
  error "narrow floorplan expected one S packet-core root, found [llength $s_roots]: $s_roots"
}
if {[llength $x0_cells] == 0 || [llength $x1_cells] == 0} {
  error "narrow floorplan could not resolve the two X-die hierarchies"
}
if {![info exists tx_prefetch_min]} {
  # The original all-10G image has 149-bit prefetch registers on both the
  # external and fabric TX adapters.  A caller with a different fabric
  # adapter may override this structural guard with its expected floor.
  set tx_prefetch_min 1200
}
if {[llength $tx_fifo_cells] == 0 || [llength $tx_prefetch_cells] < $tx_prefetch_min} {
  error "narrow floorplan failed to resolve TX timing cells fifo=[llength $tx_fifo_cells] prefetch=[llength $tx_prefetch_cells]"
}

set x0_target_slr [get_slrs -quiet SLR0]
set s_target_slr  [get_slrs -quiet SLR1]
set x1_target_slr [get_slrs -quiet SLR2]
if {[llength $x0_target_slr] != 1 || [llength $s_target_slr] != 1 ||
    [llength $x1_target_slr] != 1} {
  error "narrow floorplan requires SLR0/SLR1/SLR2"
}

create_pblock pblock_x0
resize_pblock [get_pblocks pblock_x0] -add [get_sites -quiet -of_objects $x0_target_slr]
add_cells_to_pblock [get_pblocks pblock_x0] $x0_cells
set_property CONTAIN_ROUTING false [get_pblocks pblock_x0]
set_property EXCLUDE_PLACEMENT false [get_pblocks pblock_x0]
set_property IS_SOFT false [get_pblocks pblock_x0]

create_pblock pblock_x1
resize_pblock [get_pblocks pblock_x1] -add [get_sites -quiet -of_objects $x1_target_slr]
add_cells_to_pblock [get_pblocks pblock_x1] $x1_cells
set_property CONTAIN_ROUTING false [get_pblocks pblock_x1]
set_property EXCLUDE_PLACEMENT false [get_pblocks pblock_x1]
set_property IS_SOFT false [get_pblocks pblock_x1]

create_pblock pblock_s_partition
resize_pblock [get_pblocks pblock_s_partition] -add [get_sites -quiet -of_objects $s_target_slr]
add_cells_to_pblock [get_pblocks pblock_s_partition] $s_roots
set_property CONTAIN_ROUTING false [get_pblocks pblock_s_partition]
set_property EXCLUDE_PLACEMENT false [get_pblocks pblock_s_partition]
set_property IS_SOFT false [get_pblocks pblock_s_partition]

create_pblock pblock_tx_prefetch
resize_pblock [get_pblocks pblock_tx_prefetch] -add [get_sites -quiet -of_objects $s_target_slr]
add_cells_to_pblock [get_pblocks pblock_tx_prefetch] $tx_timing_cells
set_property CONTAIN_ROUTING false [get_pblocks pblock_tx_prefetch]
set_property EXCLUDE_PLACEMENT false [get_pblocks pblock_tx_prefetch]
set_property IS_SOFT false [get_pblocks pblock_tx_prefetch]

puts "NARROW_FLOORPLAN S_roots=[llength $s_roots] SLR=SLR1"
puts "NARROW_FLOORPLAN X0_cells=[llength $x0_cells] SLR=SLR0"
puts "NARROW_FLOORPLAN X1_cells=[llength $x1_cells] SLR=SLR2"
puts "NARROW_FLOORPLAN TX_fifo_cells=[llength $tx_fifo_cells] TX_prefetch_cells=[llength $tx_prefetch_cells] min=$tx_prefetch_min SLR=SLR1"
