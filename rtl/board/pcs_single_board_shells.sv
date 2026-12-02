`timescale 1ns/1ps

// Three independent Ethernet PCS/PMA instances are used deliberately.  The
// S and X partitions are on the same FPGA, but the fabric datapath still has
// to leave Quad126 and re-enter through Quad224; there is no internal S--X
// ready/valid connection in this design.
module pcs_ext_quad124_shell(
 input wire dclk,sys_reset,pm_tick,input wire gt_refclk_p,gt_refclk_n,
 input wire [3:0] gt_rxp_in,gt_rxn_in,output wire [3:0] gt_txp_out,gt_txn_out,
 output wire [3:0] tx_clk,rx_clk,user_tx_reset,user_rx_reset,
 output wire [31:0] rx_d[0:3],input wire [31:0] tx_d[0:3],
 output wire [3:0] rx_c[0:3],input wire [3:0] tx_c[0:3],
 output wire [3:0] gt_powergood,rx_block_lock,rx_status,rx_hi_ber,gpcs_resetdone
);
`define PCS_CORE_MODULE pcs10g_ext_quad124
`include "pcs_quad4_shell_body.svh"
`undef PCS_CORE_MODULE
endmodule

module pcs_fabric_s_quad126_shell(
 input wire dclk,sys_reset,pm_tick,input wire gt_refclk_p,gt_refclk_n,
 input wire [3:0] gt_rxp_in,gt_rxn_in,output wire [3:0] gt_txp_out,gt_txn_out,
 output wire [3:0] tx_clk,rx_clk,user_tx_reset,user_rx_reset,
 output wire [31:0] rx_d[0:3],input wire [31:0] tx_d[0:3],
 output wire [3:0] rx_c[0:3],input wire [3:0] tx_c[0:3],
 output wire [3:0] gt_powergood,rx_block_lock,rx_status,rx_hi_ber,gpcs_resetdone
);
`define PCS_CORE_MODULE pcs10g_fabric_s_quad126
`include "pcs_quad4_shell_body.svh"
`undef PCS_CORE_MODULE
endmodule

module pcs_fabric_x_quad224_shell(
 input wire dclk,sys_reset,pm_tick,input wire gt_refclk_p,gt_refclk_n,
 input wire [3:0] gt_rxp_in,gt_rxn_in,output wire [3:0] gt_txp_out,gt_txn_out,
 output wire [3:0] tx_clk,rx_clk,user_tx_reset,user_rx_reset,
 output wire [31:0] rx_d[0:3],input wire [31:0] tx_d[0:3],
 output wire [3:0] rx_c[0:3],input wire [3:0] tx_c[0:3],
 output wire [3:0] gt_powergood,rx_block_lock,rx_status,rx_hi_ber,gpcs_resetdone
);
`define PCS_CORE_MODULE pcs10g_fabric_x_quad224
`include "pcs_quad4_shell_body.svh"
`undef PCS_CORE_MODULE
endmodule
