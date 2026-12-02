`timescale 1ns/1ps

// Cross 256-bit private-fabric words to a 64-bit Ethernet MAC AXI stream.
module fabric_to_axis64_async #(
  parameter integer FIFO_DEPTH=512
)(
  input wire core_clk,
  input wire tx_clk,
  input wire reset,
  input wire [fabric_pkg::FW-1:0] s_frame,
  input wire s_valid,
  output wire s_ready,
  output wire [63:0] tx_tdata,
  output wire [7:0] tx_tkeep,
  output wire tx_tvalid,
  output wire tx_tlast,
  output wire tx_tuser,
  input wire tx_tready,
  output reg [31:0] transmitted_frames
);
  import fabric_pkg::*;
  localparam OW=DW+KW+1;
  wire [OW-1:0] fifo_din=s_frame[OW-1:0];
  wire [OW-1:0] fifo_dout;
  wire fifo_full,fifo_empty,rd_rst_busy,wr_rst_busy;
  reg [1:0] slice;

  function automatic [1:0] final_slice(input [31:0] keep);
    integer i;
    begin final_slice=0;for(i=0;i<4;i=i+1) if(|keep[i*8+:8]) final_slice=i[1:0];end
  endfunction
  wire [255:0] hd=fifo_dout[255:0];
  wire [31:0] hk=fifo_dout[287:256];
  wire hl=fifo_dout[288];
  wire [1:0] last_slice=final_slice(hk);
  assign tx_tdata=hd[slice*64 +:64];
  assign tx_tkeep=hk[slice*8 +:8];
  assign tx_tvalid=!fifo_empty&&!rd_rst_busy;
  assign tx_tlast=tx_tvalid&&hl&&(slice==last_slice);
  assign tx_tuser=1'b0;
  assign s_ready=!fifo_full&&!wr_rst_busy;
  wire take=tx_tvalid&&tx_tready;
  wire pop=take&&((hl&&slice==last_slice)||(slice==3));

  always @(posedge tx_clk or posedge reset) begin
    if(reset) begin slice<=0;transmitted_frames<=0;end
    else if(take) begin
      if(tx_tlast) transmitted_frames<=transmitted_frames+1'b1;
      if(pop) slice<=0; else slice<=slice+1'b1;
    end
  end

  xpm_fifo_async #(
    .CDC_SYNC_STAGES(2),.DOUT_RESET_VALUE("0"),.ECC_MODE("no_ecc"),
    .FIFO_MEMORY_TYPE("block"),.FIFO_READ_LATENCY(0),.FIFO_WRITE_DEPTH(FIFO_DEPTH),
    .FULL_RESET_VALUE(0),.PROG_EMPTY_THRESH(8),.PROG_FULL_THRESH(FIFO_DEPTH-8),
    .RD_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1),.READ_DATA_WIDTH(OW),
    .READ_MODE("fwft"),.RELATED_CLOCKS(0),.SIM_ASSERT_CHK(0),
    .USE_ADV_FEATURES("0707"),.WAKEUP_TIME(0),.WRITE_DATA_WIDTH(OW),
    .WR_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1)
  ) fifo(
    .rst(reset),.wr_clk(core_clk),.wr_en(s_valid&&s_ready),.din(fifo_din),
    .full(fifo_full),.overflow(),.prog_full(),.wr_rst_busy(wr_rst_busy),
    .rd_clk(tx_clk),.rd_en(pop),.dout(fifo_dout),.empty(fifo_empty),
    .rd_rst_busy(rd_rst_busy),.almost_empty(),.almost_full(),.data_valid(),
    .dbiterr(),.prog_empty(),.rd_data_count(),.sbiterr(),.underflow(),
    .wr_ack(),.wr_data_count(),.sleep(1'b0),.injectdbiterr(1'b0),
    .injectsbiterr(1'b0));
endmodule
