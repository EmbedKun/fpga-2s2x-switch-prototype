`timescale 1ns/1ps

// Local build-environment compatibility for the three asynchronous FIFOs
// used by the XGMII boundaries.  The workstation's Vivado 2020.2
// xpm_fifo.sv is damaged, so use functionally equivalent Xilinx FIFO
// Generator IPs without changing the verified bridge or S/X datapath RTL.
module xpm_fifo_async #(
  parameter integer CDC_SYNC_STAGES=2,
  parameter DOUT_RESET_VALUE="0", parameter ECC_MODE="no_ecc",
  parameter FIFO_MEMORY_TYPE="block", parameter integer FIFO_READ_LATENCY=0,
  parameter integer FIFO_WRITE_DEPTH=1024, parameter integer FULL_RESET_VALUE=0,
  parameter integer PROG_EMPTY_THRESH=8, parameter integer PROG_FULL_THRESH=512,
  parameter integer RD_DATA_COUNT_WIDTH=11, parameter integer READ_DATA_WIDTH=144,
  parameter READ_MODE="fwft", parameter integer RELATED_CLOCKS=0,
  parameter integer SIM_ASSERT_CHK=0, parameter USE_ADV_FEATURES="0707",
  parameter integer WAKEUP_TIME=0, parameter integer WRITE_DATA_WIDTH=144,
  parameter integer WR_DATA_COUNT_WIDTH=11
)(
  input wire rst,wr_clk,wr_en,rd_clk,rd_en,sleep,injectdbiterr,injectsbiterr,
  input wire [WRITE_DATA_WIDTH-1:0] din,
  output wire [READ_DATA_WIDTH-1:0] dout,
  output wire full,overflow,prog_full,wr_rst_busy,empty,rd_rst_busy,
  output wire almost_empty,almost_full,data_valid,dbiterr,prog_empty,sbiterr,
  output wire underflow,wr_ack,
  output wire [RD_DATA_COUNT_WIDTH-1:0] rd_data_count,
  output wire [WR_DATA_COUNT_WIDTH-1:0] wr_data_count
);
  wire valid_i,underflow_i,wr_ack_i;
  assign almost_empty=1'b0;
  assign almost_full=1'b0;
  assign data_valid=valid_i;
  assign dbiterr=1'b0;
  assign prog_empty=1'b0;
  assign sbiterr=1'b0;
  assign underflow=underflow_i;
  assign wr_ack=wr_ack_i;

  generate
    if(WRITE_DATA_WIDTH==144 && READ_DATA_WIDTH==144 && FIFO_WRITE_DEPTH==1024) begin:G_144X1024
      wire [9:0] rdc,wrc;
      fifo144x1024 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-10){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-10){1'b0}},wrc};
    end else if(WRITE_DATA_WIDTH==144 && READ_DATA_WIDTH==144 && FIFO_WRITE_DEPTH==2048) begin:G_144X2048
      wire [10:0] rdc,wrc;
      fifo144x2048 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-11){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-11){1'b0}},wrc};
    end else if(WRITE_DATA_WIDTH==144 && READ_DATA_WIDTH==144 && FIFO_WRITE_DEPTH==4096) begin:G_144X4096
      wire [11:0] rdc,wrc;
      fifo144x4096 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-12){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-12){1'b0}},wrc};
    end else if(WRITE_DATA_WIDTH==144 && READ_DATA_WIDTH==144 && FIFO_WRITE_DEPTH==8192) begin:G_144X8192
      wire [12:0] rdc,wrc;
      fifo144x8192 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-13){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-13){1'b0}},wrc};
    end else if(WRITE_DATA_WIDTH==149 && READ_DATA_WIDTH==149 && FIFO_WRITE_DEPTH==512) begin:G_149X512
      wire [8:0] rdc,wrc;
      fifo149x512 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-9){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-9){1'b0}},wrc};
    end else if(WRITE_DATA_WIDTH==149 && READ_DATA_WIDTH==149 && FIFO_WRITE_DEPTH==2048) begin:G_149X2048
      wire [10:0] rdc,wrc;
      fifo149x2048 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-11){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-11){1'b0}},wrc};
    end else if(WRITE_DATA_WIDTH==434 && READ_DATA_WIDTH==434 && FIFO_WRITE_DEPTH==1024) begin:G_434X1024
      wire [9:0] rdc,wrc;
      fifo434x1024 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-10){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-10){1'b0}},wrc};
    end else if(WRITE_DATA_WIDTH==289 && READ_DATA_WIDTH==289 && FIFO_WRITE_DEPTH==512) begin:G_289X512
      wire [8:0] rdc,wrc;
      fifo289x512 u_fifo(.rst(rst),.wr_clk(wr_clk),.rd_clk(rd_clk),.din(din),
        .wr_en(wr_en),.rd_en(rd_en),.dout(dout),.full(full),.wr_ack(wr_ack_i),
        .overflow(overflow),.empty(empty),.valid(valid_i),.underflow(underflow_i),
        .rd_data_count(rdc),.wr_data_count(wrc),.prog_full(prog_full),
        .wr_rst_busy(wr_rst_busy),.rd_rst_busy(rd_rst_busy));
      assign rd_data_count={{(RD_DATA_COUNT_WIDTH-9){1'b0}},rdc};
      assign wr_data_count={{(WR_DATA_COUNT_WIDTH-9){1'b0}},wrc};
    end else begin:G_UNSUPPORTED
      assign dout='0;assign full=1'b1;assign overflow=1'b0;assign prog_full=1'b1;
      assign wr_rst_busy=1'b1;assign empty=1'b1;assign rd_rst_busy=1'b1;
      assign rd_data_count='0;assign wr_data_count='0;
      initial $error("unsupported xpm_fifo_async compatibility configuration width=%0d depth=%0d",
        WRITE_DATA_WIDTH,FIFO_WRITE_DEPTH);
    end
  endgenerate
endmodule
