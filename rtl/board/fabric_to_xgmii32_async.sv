`timescale 1ns/1ps

// Timing-clean transmit boundary.  The 100 MHz core converts fabric chunks
// into frame-aligned groups of four 36-bit XGMII words.  The 322.266 MHz PCS
// domain only performs a fixed 4:1 register selection and IFG insertion.
// Stage 1 preserves the received FCS as opaque bytes (GENERATE_FCS=0).
module fabric_to_xgmii32_async #(
  parameter integer FIFO_DEPTH=1024,parameter integer IFG_WORDS=3,
  parameter integer GENERATE_FCS=0,parameter integer COMPACT_META=0
)(
  input wire core_clk,input wire tx_clk,input wire reset,
  input wire [fabric_pkg::FW-1:0] s_frame,input wire s_valid,output wire s_ready,
  output reg [31:0] tx_d,output reg [3:0] tx_c,
  output reg underflow_sticky,output reg [31:0] transmitted_frames
);
  import fabric_pkg::*;
  localparam integer GROUP_W=149;
  localparam [35:0] IDLE_WORD={4'hf,32'h07070707};
  localparam ST_CORE_IDLE=0,ST_CORE_START=1,ST_CORE_MIDDLE=2,
             ST_CORE_BOUNDARY=3,ST_CORE_TERM=4,
             ST_CORE_PAD1=5,ST_CORE_PAD2=6;
  localparam ST_TX_IDLE=0,ST_TX_SEND=1,ST_TX_IFG=2;

  reg [3:0] core_reset_pipe=4'hf,tx_reset_pipe=4'hf;
  always @(posedge core_clk or posedge reset)
    if(reset) core_reset_pipe<=4'hf; else core_reset_pipe<={core_reset_pipe[2:0],1'b0};
  always @(posedge tx_clk or posedge reset)
    if(reset) tx_reset_pipe<=4'hf; else tx_reset_pipe<={tx_reset_pipe[2:0],1'b0};
  wire core_reset=core_reset_pipe[3];
  wire tx_reset=tx_reset_pipe[3];

  function automatic integer keep_count(input [31:0] keep);
    integer i;begin keep_count=0;for(i=0;i<32;i=i+1) keep_count=keep_count+keep[i];end
  endfunction
  function automatic [143:0] data_group(input [127:0] data);
    begin data_group={4'b0,data[127:96],4'b0,data[95:64],
                      4'b0,data[63:32],4'b0,data[31:0]};end
  endfunction
  // The private S<->X link may replace the six otherwise fixed preamble
  // bytes with a compact routing envelope.  /S/ and /SFD/ remain unchanged,
  // so the 10GBASE-R PCS framing is untouched and the Ethernet payload does
  // not grow by a separate transport header.
  function automatic [47:0] compact_header(input [MW-1:0] meta);
    reg [47:0] h;reg [4:0] check;integer i;
    begin
      h='0;h[47:44]=4'ha;h[43:41]=kind(meta);h[40:39]=dest(meta);
      h[38]=cosid(meta);h[37]=meta[48];h[36]=meta[128];h[35]=meta[144];
      h[34:19]=meta[79:64];
      // ACK/PFC messages contain one 32-byte logical beat.  Carry them as a
      // standards-safe 64-byte private-link frame; the compact receiver
      // removes this wire-only padding before exposing the logical beat.
      h[18:5]=(kind(meta)==0)?plen(meta):64;check=0;
      for(i=5;i<48;i=i+1) check[i%5]=check[i%5]^h[i];
      h[4:0]=check;compact_header=h;
    end
  endfunction
  function automatic [143:0] start_group(input [63:0] data,input [MW-1:0] meta);
    reg [47:0] h;
    begin
      h=compact_header(meta);
      start_group={4'b0,data[63:32],4'b0,data[31:0],
                   4'b0,(COMPACT_META?{8'hd5,h[47:24]}:32'hd5555555),
                   4'b0001,(COMPACT_META?{h[23:0],8'hfb}:32'h555555fb)};
    end
  endfunction
  function automatic [143:0] term_group(input [127:0] data,input integer count);
    integer i,word,lane;reg [143:0] value;
    begin
      value={4{IDLE_WORD}};
      for(i=0;i<16;i=i+1) begin
        word=i/4;lane=i%4;
        if(i<count) begin
          value[word*36+lane*8+:8]=data[i*8+:8];
          value[word*36+32+lane]=1'b0;
        end else if(i==count) begin
          value[word*36+lane*8+:8]=8'hfd;
          value[word*36+32+lane]=1'b1;
        end
      end
      term_group=value;
    end
  endfunction

  // ----------------------------------------------------------------------
  // 100 MHz core serializer.
  // ----------------------------------------------------------------------
  reg [2:0] core_state;
  reg [255:0] current_data;
  reg [MW-1:0] current_meta;
  reg [31:0] current_keep;
  reg current_last;
  reg [GROUP_W-1:0] fifo_din;
  reg fifo_wr_en;
  wire fifo_full,fifo_prog_full,wr_rst_busy;
  // fifo_wr_en is registered: the write requested by this state machine is
  // consumed by the XPM FIFO on the following core_clk edge.  Using only
  // `full` here can therefore over-book the final free entry during a long
  // fabric burst (one write is already in flight), silently dropping a
  // 16-byte XGMII group and causing a mid-frame TX underflow.  The XPM
  // programmable-full threshold leaves eight entries as an admission guard,
  // which is ample for the single outstanding write and pointer latency while
  // retaining full steady-state write bandwidth.
  wire group_ready=!fifo_prog_full&&!wr_rst_busy;
  wire [255:0] in_data=s_frame[255:0];
  wire [31:0] in_keep=s_frame[287:256];
  wire in_last=s_frame[288];
  wire input_fire=s_valid&&s_ready;
  integer current_bytes,next_bytes,segment_bytes;
  reg [127:0] segment;
  reg [31:0] committed_core;

  assign s_ready=(core_state==ST_CORE_IDLE)?!wr_rst_busy:
                 ((core_state==ST_CORE_BOUNDARY&&!current_last)?group_ready:1'b0);
  always @(posedge core_clk or posedge core_reset) begin
    if(core_reset) begin
      core_state<=ST_CORE_IDLE;current_data<=0;current_meta<=0;current_keep<=0;current_last<=0;
      fifo_din<=0;fifo_wr_en<=0;committed_core<=0;
    end else begin
      fifo_wr_en<=0;
      case(core_state)
        ST_CORE_IDLE:if(input_fire) begin
          current_data<=in_data;current_meta<=s_frame[FW-1:289];
          current_keep<=in_keep;current_last<=in_last;
          core_state<=ST_CORE_START;
        end
        ST_CORE_START:if(group_ready) begin
          fifo_din<={1'b0,4'd0,start_group(current_data[63:0],current_meta)};fifo_wr_en<=1;
          core_state<=ST_CORE_MIDDLE;
        end
        ST_CORE_MIDDLE:if(group_ready) begin
          current_bytes=keep_count(current_keep);
          segment=current_data[191:64];
          if(current_last&&current_bytes<24) begin
            segment_bytes=current_bytes-8;
            if(segment_bytes<0) segment_bytes=0;
            if(segment_bytes<16) begin
              fifo_din<={1'b1,segment_bytes[3:0],term_group(segment,segment_bytes)};
              fifo_wr_en<=1;committed_core<=committed_core+1'b1;
              core_state<=ST_CORE_IDLE;
            end else begin
              fifo_din<={1'b0,4'd0,data_group(segment)};fifo_wr_en<=1;
              core_state<=ST_CORE_TERM;
            end
          end else begin
            fifo_din<={1'b0,4'd0,data_group(segment)};fifo_wr_en<=1;
            core_state<=ST_CORE_BOUNDARY;
          end
        end
        ST_CORE_BOUNDARY:begin
          current_bytes=keep_count(current_keep);
          if(current_last) begin
            if(group_ready) begin
              segment=0;segment[63:0]=current_data[255:192];
              segment_bytes=current_bytes-24;
              if(segment_bytes<0) segment_bytes=0;
              if(COMPACT_META&&kind(current_meta)!=0&&current_bytes==32) begin
                // Eight real bytes plus eight zero pad bytes.  Two following
                // groups complete a 64-byte physical control frame.
                fifo_din<={1'b0,4'd0,data_group(segment)};
                fifo_wr_en<=1;core_state<=ST_CORE_PAD1;
              end else begin
                fifo_din<={1'b1,segment_bytes[3:0],term_group(segment,segment_bytes)};
                fifo_wr_en<=1;committed_core<=committed_core+1'b1;
                core_state<=ST_CORE_IDLE;
              end
            end
          end else if(input_fire) begin
            next_bytes=keep_count(in_keep);
            segment={in_data[63:0],current_data[255:192]};
            if(in_last&&next_bytes<8) begin
              segment_bytes=8+next_bytes;
              fifo_din<={1'b1,segment_bytes[3:0],term_group(segment,segment_bytes)};
              fifo_wr_en<=1;committed_core<=committed_core+1'b1;
              core_state<=ST_CORE_IDLE;
            end else begin
              fifo_din<={1'b0,4'd0,data_group(segment)};fifo_wr_en<=1;
              current_data<=in_data;current_meta<=s_frame[FW-1:289];
              current_keep<=in_keep;current_last<=in_last;
              core_state<=(in_last&&next_bytes==8)?ST_CORE_TERM:ST_CORE_MIDDLE;
            end
          end
        end
        ST_CORE_TERM:if(group_ready) begin
          fifo_din<={1'b1,4'd0,term_group(128'd0,0)};fifo_wr_en<=1;
          committed_core<=committed_core+1'b1;core_state<=ST_CORE_IDLE;
        end
        ST_CORE_PAD1:if(group_ready) begin
          fifo_din<={1'b0,4'd0,data_group(128'd0)};fifo_wr_en<=1;
          core_state<=ST_CORE_PAD2;
        end
        ST_CORE_PAD2:if(group_ready) begin
          fifo_din<={1'b1,4'd8,term_group(128'd0,8)};fifo_wr_en<=1;
          committed_core<=committed_core+1'b1;core_state<=ST_CORE_IDLE;
        end
        default:core_state<=ST_CORE_IDLE;
      endcase
    end
  end

  // ----------------------------------------------------------------------
  // 322.266 MHz fixed group unpacker.  Complete-frame count prevents the
  // transmitter from starting before every group of that frame is present.
  // ----------------------------------------------------------------------
  wire [GROUP_W-1:0] fifo_dout;
  wire fifo_empty,rd_rst_busy;
  reg fifo_rd_en;
  wire [31:0] committed_tx;
  xpm_cdc_gray #(.DEST_SYNC_FF(2),.INIT_SYNC_FF(1),.REG_OUTPUT(1),
    .SIM_ASSERT_CHK(0),.SIM_LOSSLESS_GRAY_CHK(0),.WIDTH(32)) frame_count_cdc(
    .src_clk(core_clk),.src_in_bin(committed_core),.dest_clk(tx_clk),.dest_out_bin(committed_tx));

  // The frame counter and the async-FIFO write pointer cross the same clock
  // boundary through independent synchronizers.  Without an ordering guard,
  // the counter can become visible a few tx_clk cycles before the final FIFO
  // word of that frame.  Starting on that early indication eventually drains
  // the visible words and breaks XGMII in the middle of a frame.  Delay only
  // the eligibility counter; the FIFO data path and steady-state throughput
  // are unchanged.  Sixteen 322-MHz cycles (about 50 ns) comfortably cover
  // the two CDC pipelines and BRAM/FWFT pointer visibility.
  reg [31:0] committed_guard[0:15];
  integer guard_i;
  always @(posedge tx_clk or posedge tx_reset) begin
    if(tx_reset) begin
      for(guard_i=0;guard_i<16;guard_i=guard_i+1)
        committed_guard[guard_i]<=0;
    end else begin
      committed_guard[0]<=committed_tx;
      for(guard_i=1;guard_i<16;guard_i=guard_i+1)
        committed_guard[guard_i]<=committed_guard[guard_i-1];
    end
  end
  wire [31:0] committed_safe=committed_guard[15];

  reg [1:0] tx_state,phase;
  reg [GROUP_W-1:0] group_reg;
  // IFG is at most a handful of 32-bit XGMII cycles.  Keeping this as a
  // Verilog integer previously built a needless 32-bit subtract/compare
  // path in the 10G TX clock domain.
  reg [2:0] ifg_left;
  // Deficit-idle-count accumulator.  A 32-bit XGMII boundary can only add
  // idle bytes four at a time, while the bytes following /T/ depend on the
  // frame length.  Always rounding upward makes a 1518-byte wire frame use a
  // 13-byte IFG and therefore gives the TX side a slightly lower sustained
  // rate than a standards-compliant source using a 12-byte average IFG.  DIC
  // carries the excess idle bytes into the following frame.  For the common
  // 1518-byte case this produces 13,13,13,9 bytes: minimum 9, average 12.
  reg [3:0] ifg_surplus;
  reg [31:0] transmitted_tx;
  wire group_last=group_reg[148];
  wire [3:0] term_position=group_reg[147:144];

  integer inline_idle_count,required_idle_count,added_idle_count;
  integer updated_ifg_surplus;
  reg [2:0] next_ifg;
  reg [3:0] next_ifg_surplus;
  always @* begin
    inline_idle_count=15-term_position;
    required_idle_count=IFG_WORDS*4-inline_idle_count-ifg_surplus;
    added_idle_count=(required_idle_count>0)?(required_idle_count+3)/4:0;
    updated_ifg_surplus=ifg_surplus+inline_idle_count+
                        added_idle_count*4-IFG_WORDS*4;
    if(updated_ifg_surplus<0) updated_ifg_surplus=0;
    if(updated_ifg_surplus>15) updated_ifg_surplus=15;
    next_ifg=added_idle_count[2:0];
    next_ifg_surplus=updated_ifg_surplus[3:0];
  end

  // One-entry read prefetch localizes the FWFT BRAM output.  The FSM consumes
  // one 149-bit group every four TX clocks, leaving three cycles to refill
  // this register.  This preserves the no-bubble data rate while removing
  // the former BRAM-dout -> group selector critical path.
  (* keep="true" *) reg [GROUP_W-1:0] fifo_stage;
  reg fifo_stage_valid;
  wire need_frame=(transmitted_tx!=committed_safe);
  wire fifo_stage_take=(tx_state==ST_TX_IDLE&&need_frame&&fifo_stage_valid)||
                       (tx_state==ST_TX_SEND&&phase==3&&!group_last&&fifo_stage_valid);
  always @(posedge tx_clk or posedge tx_reset) begin
    if(tx_reset) begin
      fifo_stage<=0;fifo_stage_valid<=0;fifo_rd_en<=0;
    end else begin
      fifo_rd_en<=0;
      if((!fifo_stage_valid||fifo_stage_take)&&!fifo_empty&&!rd_rst_busy) begin
        fifo_stage<=fifo_dout;fifo_stage_valid<=1;fifo_rd_en<=1;
      end else if(fifo_stage_take) fifo_stage_valid<=0;
    end
  end

  always @(posedge tx_clk or posedge tx_reset) begin
    if(tx_reset) begin
      tx_state<=ST_TX_IDLE;phase<=0;group_reg<=0;
      tx_d<=32'h07070707;tx_c<=4'hf;ifg_left<=0;ifg_surplus<=0;
      underflow_sticky<=0;transmitted_tx<=0;transmitted_frames<=0;
    end else begin
      tx_d<=32'h07070707;tx_c<=4'hf;
      case(tx_state)
        ST_TX_IDLE:if(need_frame) begin
          if(fifo_stage_valid) begin
            group_reg<=fifo_stage;phase<=0;tx_state<=ST_TX_SEND;
          end else if(fifo_empty&&!rd_rst_busy) underflow_sticky<=1;
        end
        ST_TX_SEND:begin
          case(phase)
            0:begin tx_d<=group_reg[31:0];tx_c<=group_reg[35:32];end
            1:begin tx_d<=group_reg[67:36];tx_c<=group_reg[71:68];end
            2:begin tx_d<=group_reg[103:72];tx_c<=group_reg[107:104];end
            3:begin tx_d<=group_reg[139:108];tx_c<=group_reg[143:140];end
          endcase
          if(phase==3) begin
            phase<=0;
            if(group_last) begin
              transmitted_tx<=transmitted_tx+1'b1;
              transmitted_frames<=transmitted_frames+1'b1;
              ifg_surplus<=next_ifg_surplus;
              if(next_ifg!=0) begin
                ifg_left<=next_ifg;tx_state<=ST_TX_IFG;
              end else tx_state<=ST_TX_IDLE;
            end else if(fifo_stage_valid) begin
              group_reg<=fifo_stage;
            end else begin underflow_sticky<=1;tx_state<=ST_TX_IDLE;end
          end else phase<=phase+1'b1;
        end
        ST_TX_IFG:begin
          if(ifg_left<=1) begin ifg_left<=0;tx_state<=ST_TX_IDLE;end
          else ifg_left<=ifg_left-1;
        end
        default:tx_state<=ST_TX_IDLE;
      endcase
    end
  end

  xpm_fifo_async #(
    .CDC_SYNC_STAGES(2),.DOUT_RESET_VALUE("0"),.ECC_MODE("no_ecc"),
    .FIFO_MEMORY_TYPE("block"),.FIFO_READ_LATENCY(0),.FIFO_WRITE_DEPTH(FIFO_DEPTH),
    .FULL_RESET_VALUE(0),.PROG_EMPTY_THRESH(8),.PROG_FULL_THRESH(FIFO_DEPTH-8),
    .RD_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1),.READ_DATA_WIDTH(GROUP_W),
    .READ_MODE("fwft"),.RELATED_CLOCKS(0),.SIM_ASSERT_CHK(0),
    .USE_ADV_FEATURES("0707"),.WAKEUP_TIME(0),.WRITE_DATA_WIDTH(GROUP_W),
    .WR_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1)
  ) fifo(
    .rst(core_reset),.wr_clk(core_clk),.wr_en(fifo_wr_en),.din(fifo_din),
    .full(fifo_full),.wr_rst_busy(wr_rst_busy),.rd_clk(tx_clk),.rd_en(fifo_rd_en),
    .dout(fifo_dout),.empty(fifo_empty),.rd_rst_busy(rd_rst_busy),
    .almost_empty(),.almost_full(),.data_valid(),.dbiterr(),.overflow(),.prog_empty(),
    .prog_full(fifo_prog_full),.rd_data_count(),.sbiterr(),.underflow(),.wr_ack(),.wr_data_count(),
    .sleep(1'b0),.injectdbiterr(1'b0),.injectsbiterr(1'b0));
endmodule
