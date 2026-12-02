`timescale 1ns/1ps
module fabric_xgmii_link #(
 parameter integer RX_FIFO_DEPTH=4096,
 parameter integer RX_MAX_FRAME_CHUNKS=1024,
 parameter integer TX_FIFO_DEPTH=2048,
 parameter integer COMPACT_TRANSPORT=0,
 parameter integer IFG_WORDS=3
)(
 input wire core_clk,reset,input wire rx_clk,tx_clk,
 input wire [31:0] rx_d,input wire [3:0] rx_c,output wire [31:0] tx_d,output wire [3:0] tx_c,
 input wire [fabric_pkg::FW-1:0] core_tx_d,input wire core_tx_v,output wire core_tx_r,
 output wire [fabric_pkg::FW-1:0] core_rx_d,output wire core_rx_v,input wire core_rx_r,
 output wire rx_bad_header,output wire rx_overflow,output wire tx_underflow,
 output wire [31:0] rx_accepted_frames,output wire [31:0] rx_dropped_frames,
 output wire [31:0] rx_fifo_highwater_groups,output wire [31:0] tx_transmitted_frames
);
 import fabric_pkg::*;
 wire [FW-1:0] enc_d,raw_rx,dec_d;wire enc_v,enc_r,enc_input_r,raw_v,raw_r,dec_v,dec_r;
 wire [31:0] good,bad;
 wire [31:0] rx_dropped_raw,rx_fifo_highwater_raw,tx_transmitted_raw;
 wire [2:0] ignored_detail;
 fabric_link_encap enc(.clk(core_clk),.rst(reset),.s_frame(core_tx_d),.s_valid(core_tx_v),
   .s_ready(enc_input_r),.m_frame(enc_d),.m_valid(enc_v),.m_ready(enc_r));
 wire [FW-1:0] tx_source_d=COMPACT_TRANSPORT?core_tx_d:enc_d;
 wire tx_source_v=COMPACT_TRANSPORT?core_tx_v:enc_v;
 assign core_tx_r=COMPACT_TRANSPORT?enc_r:enc_input_r;
 fabric_to_xgmii32_async #(.FIFO_DEPTH(TX_FIFO_DEPTH),.IFG_WORDS(IFG_WORDS),
   .GENERATE_FCS(0),.COMPACT_META(COMPACT_TRANSPORT)) tx(
   .core_clk(core_clk),.tx_clk(tx_clk),.reset(reset),.s_frame(tx_source_d),.s_valid(tx_source_v),.s_ready(enc_r),
   .tx_d(tx_d),.tx_c(tx_c),.underflow_sticky(tx_underflow),
   .transmitted_frames(tx_transmitted_raw));
 wire rx_protocol_error;wire [2:0] rx_protocol_detail;
 xgmii32_to_fabric_async #(.SOURCE_PORT(0),.FIFO_DEPTH(RX_FIFO_DEPTH),
   .MAX_FRAME_CHUNKS(RX_MAX_FRAME_CHUNKS),.PRESERVE_FCS(0),
   .COMPACT_META(COMPACT_TRANSPORT)) rx(
   .rx_clk(rx_clk),.core_clk(core_clk),.reset(reset),.rx_d(rx_d),.rx_c(rx_c),
   .m_valid(raw_v),.m_ready(raw_r),.m_frame(raw_rx),.overflow_sticky(rx_overflow),
   .protocol_error_sticky(rx_protocol_error),.protocol_detail_sticky(rx_protocol_detail),
   .accepted_frames(rx_accepted_frames),.dropped_frames(rx_dropped_raw),
   .fifo_highwater_groups(rx_fifo_highwater_raw));
 fabric_link_decap dec(.clk(core_clk),.rst(reset),.s_frame(raw_rx),.s_valid(raw_v),.s_ready(dec_r),
   .m_frame(dec_d),.m_valid(dec_v),.m_ready(core_rx_r),.good_packets(good),
   .bad_headers(bad),.bad_header_sticky());
 assign raw_r=COMPACT_TRANSPORT?core_rx_r:dec_r;
 assign core_rx_d=COMPACT_TRANSPORT?raw_rx:dec_d;
 assign core_rx_v=COMPACT_TRANSPORT?raw_v:dec_v;
 assign rx_bad_header=COMPACT_TRANSPORT?rx_protocol_error:(bad!=0);

 // The accepted counter is generated in core_clk.  The whole-frame drop and
 // FIFO high-water counters are generated in the lane RX clock, while the TX
 // frame counter is generated in the lane TX clock.  Cross the monotonic
 // diagnostics as Gray-coded counters before scanning them from core_clk.
 xpm_cdc_gray #(.DEST_SYNC_FF(2),.INIT_SYNC_FF(1),.REG_OUTPUT(1),
   .SIM_ASSERT_CHK(0),.SIM_LOSSLESS_GRAY_CHK(0),.WIDTH(32)) rx_drop_cdc(
   .src_clk(rx_clk),.src_in_bin(rx_dropped_raw),
   .dest_clk(core_clk),.dest_out_bin(rx_dropped_frames));
 xpm_cdc_gray #(.DEST_SYNC_FF(2),.INIT_SYNC_FF(1),.REG_OUTPUT(1),
   .SIM_ASSERT_CHK(0),.SIM_LOSSLESS_GRAY_CHK(0),.WIDTH(32)) rx_highwater_cdc(
   .src_clk(rx_clk),.src_in_bin(rx_fifo_highwater_raw),
   .dest_clk(core_clk),.dest_out_bin(rx_fifo_highwater_groups));
 xpm_cdc_gray #(.DEST_SYNC_FF(2),.INIT_SYNC_FF(1),.REG_OUTPUT(1),
   .SIM_ASSERT_CHK(0),.SIM_LOSSLESS_GRAY_CHK(0),.WIDTH(32)) tx_count_cdc(
   .src_clk(tx_clk),.src_in_bin(tx_transmitted_raw),
   .dest_clk(core_clk),.dest_out_bin(tx_transmitted_frames));
endmodule
