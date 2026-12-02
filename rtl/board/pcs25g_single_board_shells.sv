`timescale 1ns/1ps

module mac25g_fabric_s_quad126_shell(
 input wire dclk,sys_reset,pm_tick,input wire gt_refclk_p,gt_refclk_n,
 input wire [3:0] gt_rxp_in,gt_rxn_in,output wire [3:0] gt_txp_out,gt_txn_out,
 output wire [3:0] tx_clk,rx_clk,user_tx_reset,user_rx_reset,
 output wire [63:0] rx_tdata[0:3],input wire [63:0] tx_tdata[0:3],
 output wire [7:0] rx_tkeep[0:3],input wire [7:0] tx_tkeep[0:3],
 output wire [3:0] rx_tvalid,rx_tlast,rx_tuser,
 input wire [3:0] tx_tvalid,tx_tlast,tx_tuser,output wire [3:0] tx_tready,
 output wire [3:0] gt_powergood,rx_block_lock,rx_status,rx_hi_ber,gpcs_resetdone
);
`define MAC25_CORE_MODULE mac25g_fabric_s_quad126
`include "pcs25g_quad4_shell_body.svh"
`undef MAC25_CORE_MODULE
endmodule

module mac25g_fabric_x_quad224_shell(
 input wire dclk,sys_reset,pm_tick,input wire gt_refclk_p,gt_refclk_n,
 input wire [3:0] gt_rxp_in,gt_rxn_in,output wire [3:0] gt_txp_out,gt_txn_out,
 output wire [3:0] tx_clk,rx_clk,user_tx_reset,user_rx_reset,
 output wire [63:0] rx_tdata[0:3],input wire [63:0] tx_tdata[0:3],
 output wire [7:0] rx_tkeep[0:3],input wire [7:0] tx_tkeep[0:3],
 output wire [3:0] rx_tvalid,rx_tlast,rx_tuser,
 input wire [3:0] tx_tvalid,tx_tlast,tx_tuser,output wire [3:0] tx_tready,
 output wire [3:0] gt_powergood,rx_block_lock,rx_status,rx_hi_ber,gpcs_resetdone
);
`define MAC25_CORE_MODULE mac25g_fabric_x_quad224
`include "pcs25g_quad4_shell_body.svh"
`undef MAC25_CORE_MODULE
endmodule
