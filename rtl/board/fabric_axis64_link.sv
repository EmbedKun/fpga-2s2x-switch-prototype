`timescale 1ns/1ps

// One full-duplex 25G internal edge: compact metadata, 64-bit MAC AXI and
// asynchronous clock crossing.  Four instances map the K2,2 edges.
module fabric_axis64_link #(
  parameter integer RX_FIFO_DEPTH=1024,
  parameter integer RX_MAX_FRAME_CHUNKS=256,
  parameter integer TX_FIFO_DEPTH=512
)(
  input wire core_clk,input wire reset,input wire rx_clk,input wire tx_clk,
  input wire [63:0] rx_tdata,input wire [7:0] rx_tkeep,
  input wire rx_tvalid,input wire rx_tlast,input wire rx_tuser,
  output wire [63:0] tx_tdata,output wire [7:0] tx_tkeep,
  output wire tx_tvalid,output wire tx_tlast,output wire tx_tuser,
  input wire tx_tready,
  input wire [fabric_pkg::FW-1:0] core_tx_d,input wire core_tx_v,output wire core_tx_r,
  output wire [fabric_pkg::FW-1:0] core_rx_d,output wire core_rx_v,input wire core_rx_r,
  output wire rx_bad_header,output wire rx_overflow,
  output wire [31:0] rx_accepted_frames,output wire [31:0] rx_dropped_frames,
  output wire [31:0] tx_transmitted_frames
);
  import fabric_pkg::*;
  wire [FW-1:0] enc_d,raw_d,dec_d;
  wire enc_v,enc_r,raw_v,raw_r,dec_v;
  wire [31:0] bad_frames,good_packets,bad_headers;
  fabric_link_compact8_encap enc(
    .clk(core_clk),.rst(reset),.s_frame(core_tx_d),.s_valid(core_tx_v),
    .s_ready(core_tx_r),.m_frame(enc_d),.m_valid(enc_v),.m_ready(enc_r));
  fabric_to_axis64_async #(.FIFO_DEPTH(TX_FIFO_DEPTH)) tx(
    .core_clk(core_clk),.tx_clk(tx_clk),.reset(reset),.s_frame(enc_d),
    .s_valid(enc_v),.s_ready(enc_r),.tx_tdata(tx_tdata),.tx_tkeep(tx_tkeep),
    .tx_tvalid(tx_tvalid),.tx_tlast(tx_tlast),.tx_tuser(tx_tuser),
    .tx_tready(tx_tready),.transmitted_frames(tx_transmitted_frames));
  axis64_to_fabric_raw_async #(.FIFO_DEPTH(RX_FIFO_DEPTH),
    .MAX_FRAME_CHUNKS(RX_MAX_FRAME_CHUNKS)) rx(
    .rx_clk(rx_clk),.core_clk(core_clk),.reset(reset),.rx_tdata(rx_tdata),
    .rx_tkeep(rx_tkeep),.rx_tvalid(rx_tvalid),.rx_tlast(rx_tlast),
    .rx_tuser(rx_tuser),.m_frame(raw_d),.m_valid(raw_v),.m_ready(raw_r),
    .overflow_sticky(rx_overflow),.accepted_frames(rx_accepted_frames),
    .dropped_frames(rx_dropped_frames),.bad_frames(bad_frames));
  fabric_link_compact8_decap dec(
    .clk(core_clk),.rst(reset),.s_frame(raw_d),.s_valid(raw_v),.s_ready(raw_r),
    .m_frame(dec_d),.m_valid(dec_v),.m_ready(core_rx_r),
    .good_packets(good_packets),.bad_headers(bad_headers),
    .bad_header_sticky(rx_bad_header));
  assign core_rx_d=dec_d;
  assign core_rx_v=dec_v;
endmodule
