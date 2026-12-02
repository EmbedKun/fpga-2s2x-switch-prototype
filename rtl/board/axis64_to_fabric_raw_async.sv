`timescale 1ns/1ps

// Receive a 64-bit Ethernet-MAC AXI stream and cross it into the 256-bit
// private-fabric stream.  This adapter intentionally does not decode an
// external Ethernet header; fabric_link_compact8_decap restores metadata.
module axis64_to_fabric_raw_async #(
  parameter integer FIFO_DEPTH=1024,
  parameter integer MAX_FRAME_CHUNKS=256
)(
  input wire rx_clk,
  input wire core_clk,
  input wire reset,
  input wire [63:0] rx_tdata,
  input wire [7:0] rx_tkeep,
  input wire rx_tvalid,
  input wire rx_tlast,
  input wire rx_tuser,
  output wire [fabric_pkg::FW-1:0] m_frame,
  output wire m_valid,
  input wire m_ready,
  output reg overflow_sticky,
  output reg [31:0] accepted_frames,
  output reg [31:0] dropped_frames,
  output reg [31:0] bad_frames
);
  import fabric_pkg::*;
  reg [255:0] pack_data;
  reg [31:0] pack_keep;
  reg [1:0] phase;
  reg active,accept;
  reg [FW-1:0] fifo_din;
  reg fifo_wr_en;
  wire [FW-1:0] fifo_dout;
  wire fifo_full,fifo_empty,fifo_prog_full,fifo_overflow,rd_rst_busy,wr_rst_busy;

  wire [255:0] completed_data=pack_data | ({{192{1'b0}},rx_tdata} << (phase*64));
  wire [31:0] completed_keep=pack_keep | ({{24{1'b0}},rx_tkeep} << (phase*8));

  always @(posedge rx_clk or posedge reset) begin
    if(reset) begin
      pack_data<=0;pack_keep<=0;phase<=0;active<=0;accept<=0;
      fifo_din<=0;fifo_wr_en<=0;overflow_sticky<=0;
      accepted_frames<=0;dropped_frames<=0;bad_frames<=0;
    end else begin
      fifo_wr_en<=0;
      if(fifo_overflow) overflow_sticky<=1;
      if(rx_tvalid) begin
        if(!active) begin
          active<=1;
          accept<=!fifo_prog_full&&!wr_rst_busy;
          phase<=0;pack_data<=0;pack_keep<=0;
          if(fifo_prog_full||wr_rst_busy) dropped_frames<=dropped_frames+1'b1;
        end
        if(active?accept:(!fifo_prog_full&&!wr_rst_busy)) begin
          pack_data[phase*64 +:64]<=rx_tdata;
          pack_keep[phase*8 +:8]<=rx_tkeep;
          if(rx_tlast||phase==3) begin
            if(!fifo_full&&!wr_rst_busy) begin
              fifo_din<={{MW{1'b0}},rx_tlast,completed_keep,completed_data};
              fifo_wr_en<=1;
            end else begin
              overflow_sticky<=1;accept<=0;
            end
            pack_data<=0;pack_keep<=0;phase<=0;
          end else phase<=phase+1'b1;
        end
        if(rx_tlast) begin
          active<=0;accept<=0;phase<=0;
          if(active?accept:(!fifo_prog_full&&!wr_rst_busy)) accepted_frames<=accepted_frames+1'b1;
          if(rx_tuser) bad_frames<=bad_frames+1'b1;
        end
      end
    end
  end

  assign m_frame=fifo_dout;
  assign m_valid=!fifo_empty&&!rd_rst_busy;
  xpm_fifo_async #(
    .CDC_SYNC_STAGES(2),.DOUT_RESET_VALUE("0"),.ECC_MODE("no_ecc"),
    .FIFO_MEMORY_TYPE("block"),.FIFO_READ_LATENCY(0),.FIFO_WRITE_DEPTH(FIFO_DEPTH),
    .FULL_RESET_VALUE(0),.PROG_EMPTY_THRESH(8),
    .PROG_FULL_THRESH(FIFO_DEPTH-MAX_FRAME_CHUNKS),
    .RD_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1),.READ_DATA_WIDTH(FW),
    .READ_MODE("fwft"),.RELATED_CLOCKS(0),.SIM_ASSERT_CHK(0),
    .USE_ADV_FEATURES("0707"),.WAKEUP_TIME(0),.WRITE_DATA_WIDTH(FW),
    .WR_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1)
  ) fifo(
    .rst(reset),.wr_clk(rx_clk),.wr_en(fifo_wr_en),.din(fifo_din),
    .full(fifo_full),.overflow(fifo_overflow),.prog_full(fifo_prog_full),
    .wr_rst_busy(wr_rst_busy),.rd_clk(core_clk),.rd_en(m_valid&&m_ready),
    .dout(fifo_dout),.empty(fifo_empty),.rd_rst_busy(rd_rst_busy),
    .almost_empty(),.almost_full(),.data_valid(),.dbiterr(),.prog_empty(),
    .rd_data_count(),.sbiterr(),.underflow(),.wr_ack(),.wr_data_count(),
    .sleep(1'b0),.injectdbiterr(1'b0),.injectsbiterr(1'b0));
endmodule
