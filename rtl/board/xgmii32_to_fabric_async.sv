`timescale 1ns/1ps

// Timing-clean receive boundary for the 32-bit, 322.266 MHz PCS XGMII port.
// The PCS domain only aligns four 36-bit words to /S/ and pads after /T/.
// Header parsing and 256-bit cell assembly run in the 100 MHz core domain.
module xgmii32_to_fabric_async #(
  parameter integer SOURCE_PORT=0,
  parameter integer FIFO_DEPTH=8192,
  parameter integer MAX_FRAME_CHUNKS=512,
  parameter integer PRESERVE_FCS=0,
  parameter integer COMPACT_META=0
)(
  input  wire rx_clk,input wire core_clk,input wire reset,
  input  wire [31:0] rx_d,input wire [3:0] rx_c,
  output wire m_valid,input wire m_ready,
  output wire [fabric_pkg::FW-1:0] m_frame,
  output reg overflow_sticky,output reg protocol_error_sticky,
  output reg [2:0] protocol_detail_sticky,
  output reg [31:0] accepted_frames,output reg [31:0] dropped_frames,
  output reg [31:0] fifo_highwater_groups
);
  import fabric_pkg::*;
  localparam integer GROUP_W=144;
  localparam [35:0] IDLE_WORD={4'hf,32'h07070707};

  // Common reset asserts asynchronously but is released independently and
  // synchronously in both clock domains.  This prevents a marginal PCS clock
  // phase at board startup from leaving one lane in a different state.
  reg [3:0] rx_reset_pipe=4'hf,core_reset_pipe=4'hf;
  always @(posedge rx_clk or posedge reset)
    if(reset) rx_reset_pipe<=4'hf; else rx_reset_pipe<={rx_reset_pipe[2:0],1'b0};
  always @(posedge core_clk or posedge reset)
    if(reset) core_reset_pipe<=4'hf; else core_reset_pipe<={core_reset_pipe[2:0],1'b0};
  wire rx_reset=rx_reset_pipe[3];
  wire core_reset=core_reset_pipe[3];

  function automatic has_code(input [31:0] d,input [3:0] c,input [7:0] code);
    integer i;begin has_code=0;for(i=0;i<4;i=i+1)
      if(c[i]&&d[i*8+:8]==code) has_code=1;end
  endfunction
  // Register the PCS boundary before start/terminate decoding.  Besides
  // isolating the generated PCS hierarchy from our parser, this cuts the
  // former PCS-output -> has_code/case -> FIFO-input path at the 10G XGMII
  // clock.  The data and control buses are delayed together, so this changes
  // latency by one RX clock only and does not change frame semantics.
  (* keep="true" *) reg [31:0] rx_d_q;
  (* keep="true" *) reg [3:0]  rx_c_q;
  always @(posedge rx_clk or posedge rx_reset) begin
    if(rx_reset) begin
      rx_d_q<=32'h07070707;
      rx_c_q<=4'hf;
    end else begin
      rx_d_q<=rx_d;
      rx_c_q<=rx_c;
    end
  end
  wire has_start=has_code(rx_d_q,rx_c_q,8'hfb);
  wire has_term =has_code(rx_d_q,rx_c_q,8'hfd);
  wire [35:0] rx_word={rx_c_q,rx_d_q};

  // 322.266 MHz domain: fixed four-word frame-aligned packer only.
  reg rx_active,rx_accept;
  reg [1:0] rx_phase;
  reg [GROUP_W-1:0] rx_pack,fifo_din;
  reg fifo_wr_en;
  localparam integer FIFO_COUNT_W=$clog2(FIFO_DEPTH)+1;
  wire fifo_full,fifo_prog_full,fifo_overflow,wr_rst_busy;
  wire [FIFO_COUNT_W-1:0] fifo_wr_data_count;
  always @(posedge rx_clk or posedge rx_reset) begin
    if(rx_reset) begin
      rx_active<=0;rx_accept<=0;rx_phase<=0;rx_pack<={4{IDLE_WORD}};
      fifo_din<=0;fifo_wr_en<=0;overflow_sticky<=0;dropped_frames<=0;
      fifo_highwater_groups<=0;
    end else begin
      fifo_wr_en<=0;
      if(fifo_wr_data_count>fifo_highwater_groups)
        fifo_highwater_groups<=fifo_wr_data_count;
      if(fifo_overflow) overflow_sticky<=1;
      if(has_start) begin
        if(rx_active&&rx_accept) dropped_frames<=dropped_frames+1'b1;
        rx_active<=1;rx_accept<=!fifo_prog_full&&!wr_rst_busy;
        if(fifo_prog_full||wr_rst_busy) dropped_frames<=dropped_frames+1'b1;
        rx_phase<=1;rx_pack<={{3{IDLE_WORD}},rx_word};
      end else if(rx_active) begin
        if(rx_accept) begin
          case(rx_phase)
            0:rx_pack[35:0]<=rx_word;
            1:rx_pack[71:36]<=rx_word;
            2:rx_pack[107:72]<=rx_word;
            3:rx_pack[143:108]<=rx_word;
          endcase
          if(has_term) begin
            case(rx_phase)
              0:fifo_din<={{3{IDLE_WORD}},rx_word};
              1:fifo_din<={{2{IDLE_WORD}},rx_word,rx_pack[35:0]};
              2:fifo_din<={IDLE_WORD,rx_word,rx_pack[71:0]};
              3:fifo_din<={rx_word,rx_pack[107:0]};
            endcase
            if(!fifo_full&&!wr_rst_busy) fifo_wr_en<=1;
            else begin overflow_sticky<=1;dropped_frames<=dropped_frames+1'b1;end
          end else if(rx_phase==3) begin
            fifo_din<={rx_word,rx_pack[107:0]};
            if(!fifo_full&&!wr_rst_busy) fifo_wr_en<=1;
            else begin
              overflow_sticky<=1;rx_accept<=0;dropped_frames<=dropped_frames+1'b1;
            end
          end
        end
        if(has_term) begin rx_active<=0;rx_accept<=0;rx_phase<=0;end
        else rx_phase<=rx_phase+1'b1;
      end
    end
  end

  // 100 MHz domain: validate groups, decode WS22 and assemble fabric beats.
  wire [GROUP_W-1:0] fifo_dout;
  wire fifo_empty,rd_rst_busy;
  reg [FW-1:0] out_frame;
  reg out_valid;
  reg core_active,tail_pending;
  reg [255:0] chunk_data,tail_data;
  reg [5:0] chunk_count;
  reg [31:0] tail_keep;
  reg [15:0] bytes_captured,expected_bytes;
  reg [MW-1:0] frame_meta,tail_meta;

  wire [31:0] gd0=fifo_dout[31:0];
  wire [3:0]  gc0=fifo_dout[35:32];
  wire [31:0] gd1=fifo_dout[67:36];
  wire [3:0]  gc1=fifo_dout[71:68];
  wire [31:0] gd2=fifo_dout[103:72];
  wire [3:0]  gc2=fifo_dout[107:104];
  wire [31:0] gd3=fifo_dout[139:108];
  wire [3:0]  gc3=fifo_dout[143:140];
  wire [127:0] group_bytes={gd3,gd2,gd1,gd0};
  wire [15:0] group_ctrl={gc3,gc2,gc1,gc0};
  wire [47:0] compact_wire_header={gd1[23:0],gd0[31:8]};

  function automatic [4:0] compact_check(input [47:0] h);
    reg [4:0] value;integer ci;
    begin
      value=0;for(ci=5;ci<48;ci=ci+1) value[ci%5]=value[ci%5]^h[ci];
      compact_check=value;
    end
  endfunction
  wire compact_header_ok=compact_wire_header[47:44]==4'ha &&
                         compact_wire_header[4:0]==compact_check(compact_wire_header);

  integer scan_start,term_index,valid_bytes;
  reg [127:0] group_payload;
  reg bad_data_control;
  always @* begin
    scan_start=core_active?0:8;term_index=16;
    for(integer t=0;t<16;t=t+1)
      if(t>=scan_start&&group_ctrl[t]&&group_bytes[t*8+:8]==8'hfd&&term_index==16)
        term_index=t;
    valid_bytes=(term_index<16?term_index:16)-scan_start;
    if(valid_bytes<0) valid_bytes=0;
    group_payload=0;bad_data_control=0;
    for(integer b=0;b<16;b=b+1) if(b<valid_bytes) begin
      group_payload[b*8+:8]=group_bytes[(scan_start+b)*8+:8];
      if(group_ctrl[scan_start+b]) bad_data_control=1;
    end
  end
  wire group_has_term=(term_index<16);
  wire first_group_ok=gc0[0]&&gd0[7:0]==8'hfb&&gc0[3:1]==0&&
                      gc1==0&&gd1[31:24]==8'hd5&&
                      (!COMPACT_META||compact_header_ok);

  function automatic [31:0] keep_n(input integer n);
    integer k;begin for(k=0;k<32;k=k+1) keep_n[k]=(k<n);end
  endfunction
  function automatic [MW-1:0] decode_meta(input [255:0] first_data,input [47:0] compact);
    integer d,c,n;reg [31:0] id;reg [MW-1:0] decoded;
    begin
      id={first_data[151:144],first_data[159:152],first_data[167:160],first_data[175:168]};
      if(COMPACT_META) begin
        d=compact[40:39];c=compact[38];
        // Compact control messages are padded to 64 bytes on the private
        // physical link, but remain one 32-byte logical fabric beat.
        n=(compact[43:41]==0)?
          ({2'b0,compact[18:5]}+(PRESERVE_FCS?4:0)):32;
        decoded=make_meta(compact[37],compact[36],d,c,n,id,compact[35]);
        decoded[142:140]=compact[43:41];decoded[79:64]=compact[34:19];
      end else begin
        d=first_data[47:40]&8'h03;c=first_data[128];
        n={first_data[119:112],first_data[127:120]}+(PRESERVE_FCS?4:0);
        decoded=make_meta(SOURCE_PORT/2,SOURCE_PORT%2,d,c,n,id,0);
      end
      decode_meta=decoded;
    end
  endfunction

  // A ready consumer frees the current output beat on this edge, so the
  // parser may consume the next 16-byte group without inserting a bubble.
  // This is required to sustain a 10 Gb/s port at a 100 MHz core clock.
  wire output_slot=!out_valid||m_ready;
  wire take_group=!fifo_empty&&!rd_rst_busy&&output_slot&&!tail_pending;
  wire fifo_rd_en=take_group;
  reg [255:0] assembled,header_image;
  reg [47:0] frame_compact_header;
  reg frame_meta_decoded;
  reg compact_control_hold;
  reg [255:0] compact_control_data;
  integer total_count,left_count;
  always @(posedge core_clk or posedge core_reset) begin
    if(core_reset) begin
      out_frame<=0;out_valid<=0;core_active<=0;tail_pending<=0;
      chunk_data<=0;tail_data<=0;chunk_count<=0;tail_keep<=0;
      bytes_captured<=0;expected_bytes<=0;frame_meta<=0;tail_meta<=0;
      frame_compact_header<=0;frame_meta_decoded<=0;
      compact_control_hold<=0;compact_control_data<=0;
      protocol_error_sticky<=0;protocol_detail_sticky<=0;accepted_frames<=0;
    end else begin
      if(out_valid&&m_ready) out_valid<=0;
      if(output_slot&&tail_pending) begin
        out_frame<={tail_meta,1'b1,tail_keep,tail_data};
        out_valid<=1;tail_pending<=0;
      end else if(take_group) begin
        if(!core_active) begin
          if(!first_group_ok||valid_bytes!=8||group_has_term) begin
`ifndef SYNTHESIS
            $display("RX_FIRST_GROUP_ERROR src=%0d t=%0t active=%0b valid=%0d term=%0b gd0=%08x gc0=%x gd1=%08x gc1=%x",
              SOURCE_PORT,$time,core_active,valid_bytes,group_has_term,gd0,gc0,gd1,gc1);
`endif
            protocol_error_sticky<=1;protocol_detail_sticky[0]<=1;
            core_active<=0;chunk_count<=0;
          end else begin
            core_active<=1;chunk_data<={192'd0,group_payload[63:0]};
            chunk_count<=8;bytes_captured<=8;
            expected_bytes<=COMPACT_META?{2'b0,compact_wire_header[18:5]}:0;
            frame_compact_header<=compact_wire_header;
            frame_meta<=0;frame_meta_decoded<=0;compact_control_hold<=0;
          end
        end else if(bad_data_control) begin
`ifndef SYNTHESIS
          $display("RX_DATA_CONTROL_ERROR src=%0d t=%0t count=%0d valid=%0d ctrl=%04x bytes=%032x",
            SOURCE_PORT,$time,chunk_count,valid_bytes,group_ctrl,group_bytes);
`endif
          protocol_error_sticky<=1;protocol_detail_sticky[1]<=1;
          core_active<=0;chunk_count<=0;
        end else if(chunk_count==8) begin
          assembled=chunk_data;assembled[191:64]=group_payload;header_image=assembled;
          if(!frame_meta_decoded&&valid_bytes>=14) begin
            if(!COMPACT_META)
              expected_bytes<={header_image[119:112],header_image[127:120]}+
                              (PRESERVE_FCS?4:0);
            frame_meta<=decode_meta(header_image,frame_compact_header);
            frame_meta_decoded<=1;
            if((COMPACT_META?{2'b0,frame_compact_header[18:5]}:
                {header_image[119:112],header_image[127:120]})<32||
               (COMPACT_META?{2'b0,frame_compact_header[18:5]}:
                {header_image[119:112],header_image[127:120]})>16376) begin
              protocol_error_sticky<=1;protocol_detail_sticky[2]<=1;
            end
          end
          bytes_captured<=bytes_captured+valid_bytes;
          if(group_has_term) begin
            // A frame may end while the assembler holds eight residual bytes.
            // Append the terminal group's data and emit one partial final beat.
            out_frame<={frame_meta,1'b1,keep_n(8+valid_bytes),assembled};out_valid<=1;
            accepted_frames<=accepted_frames+1'b1;core_active<=0;chunk_count<=0;
            if(bytes_captured+valid_bytes!=expected_bytes) begin
              protocol_error_sticky<=1;protocol_detail_sticky[2]<=1;
            end
          end else if(valid_bytes!=16) begin
`ifndef SYNTHESIS
            $display("RX_SHORT_GROUP_ERROR src=%0d t=%0t count=8 valid=%0d ctrl=%04x bytes=%032x",
              SOURCE_PORT,$time,valid_bytes,group_ctrl,group_bytes);
`endif
            protocol_error_sticky<=1;protocol_detail_sticky[1]<=1;
            core_active<=0;chunk_count<=0;
          end else begin chunk_data<=assembled;chunk_count<=24;end
        end else if(chunk_count==24) begin
          total_count=24+valid_bytes;assembled=chunk_data;
          for(integer a=0;a<8;a=a+1)
            if(a<valid_bytes) assembled[(24+a)*8+:8]=group_payload[a*8+:8];
          bytes_captured<=bytes_captured+valid_bytes;
          if(valid_bytes>=8) begin
            if(COMPACT_META&&frame_compact_header[43:41]!=0&&
               compact_control_hold&&group_has_term) begin
              // Consume the wire-only pad and expose exactly the original
              // 32-byte ACK/PFC beat to the credit/flow-control logic.
              out_frame<={frame_meta,1'b1,32'hffffffff,compact_control_data};
              out_valid<=1;accepted_frames<=accepted_frames+1'b1;
              core_active<=0;chunk_count<=0;compact_control_hold<=0;
              if(bytes_captured+valid_bytes!=expected_bytes) begin
                protocol_error_sticky<=1;protocol_detail_sticky[2]<=1;
              end
            end else if(COMPACT_META&&frame_compact_header[43:41]!=0&&
                        !compact_control_hold) begin
              // The first 32 logical bytes are complete.  Hold them until
              // the padded physical frame terminates, instead of emitting a
              // second logical control beat for the padding.
              compact_control_data<=assembled;compact_control_hold<=1;
              left_count=valid_bytes-8;
              chunk_data<={192'd0,group_payload[127:64]};
              chunk_count<=left_count;
              if(group_has_term) begin
                out_frame<={frame_meta,1'b1,32'hffffffff,assembled};out_valid<=1;
                accepted_frames<=accepted_frames+1'b1;core_active<=0;
                compact_control_hold<=0;
              end
            end else if(group_has_term&&valid_bytes==8) begin
              out_frame<={frame_meta,1'b1,32'hffffffff,assembled};out_valid<=1;
              accepted_frames<=accepted_frames+1'b1;core_active<=0;chunk_count<=0;
              if(bytes_captured+valid_bytes!=expected_bytes) begin
                protocol_error_sticky<=1;protocol_detail_sticky[2]<=1;
              end
            end else begin
              out_frame<={frame_meta,1'b0,32'hffffffff,assembled};out_valid<=1;
              left_count=valid_bytes-8;
              chunk_data<={192'd0,group_payload[127:64]};
              chunk_count<=left_count;
              if(group_has_term) begin
                if(left_count>0) begin
                  tail_data<={192'd0,group_payload[127:64]};
                  tail_keep<=keep_n(left_count);tail_meta<=frame_meta;tail_pending<=1;
                end
                accepted_frames<=accepted_frames+1'b1;core_active<=0;
                if(bytes_captured+valid_bytes!=expected_bytes) begin
                  protocol_error_sticky<=1;protocol_detail_sticky[2]<=1;
                end
              end
            end
          end else if(group_has_term) begin
            out_frame<={frame_meta,1'b1,keep_n(total_count),assembled};out_valid<=1;
            accepted_frames<=accepted_frames+1'b1;core_active<=0;chunk_count<=0;
            if(bytes_captured+valid_bytes!=expected_bytes) begin
              protocol_error_sticky<=1;protocol_detail_sticky[2]<=1;
            end
          end else begin
`ifndef SYNTHESIS
            $display("RX_STATE_ERROR src=%0d t=%0t count=24 valid=%0d term=%0b",
              SOURCE_PORT,$time,valid_bytes,group_has_term);
`endif
            protocol_error_sticky<=1;protocol_detail_sticky[1]<=1;
            core_active<=0;chunk_count<=0;
          end
        end else begin
`ifndef SYNTHESIS
          $display("RX_COUNT_ERROR src=%0d t=%0t count=%0d valid=%0d term=%0b",
            SOURCE_PORT,$time,chunk_count,valid_bytes,group_has_term);
`endif
          protocol_error_sticky<=1;protocol_detail_sticky[1]<=1;
          core_active<=0;chunk_count<=0;
        end
      end
    end
  end

  assign m_frame=out_frame;assign m_valid=out_valid;
  xpm_fifo_async #(
    .CDC_SYNC_STAGES(2),.DOUT_RESET_VALUE("0"),.ECC_MODE("no_ecc"),
    .FIFO_MEMORY_TYPE("block"),.FIFO_READ_LATENCY(0),.FIFO_WRITE_DEPTH(FIFO_DEPTH),
    .FULL_RESET_VALUE(0),.PROG_EMPTY_THRESH(8),
    .PROG_FULL_THRESH(FIFO_DEPTH-MAX_FRAME_CHUNKS),
    .RD_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1),.READ_DATA_WIDTH(GROUP_W),
    .READ_MODE("fwft"),.RELATED_CLOCKS(0),.SIM_ASSERT_CHK(0),
    .USE_ADV_FEATURES("0707"),.WAKEUP_TIME(0),.WRITE_DATA_WIDTH(GROUP_W),
    .WR_DATA_COUNT_WIDTH($clog2(FIFO_DEPTH)+1)
  ) fifo(
    .rst(rx_reset),.wr_clk(rx_clk),.wr_en(fifo_wr_en),.din(fifo_din),
    .full(fifo_full),.overflow(fifo_overflow),.prog_full(fifo_prog_full),
    .wr_rst_busy(wr_rst_busy),.rd_clk(core_clk),.rd_en(fifo_rd_en),
    .dout(fifo_dout),.empty(fifo_empty),.rd_rst_busy(rd_rst_busy),
    .almost_empty(),.almost_full(),.data_valid(),.dbiterr(),.prog_empty(),
    .rd_data_count(),.sbiterr(),.underflow(),.wr_ack(),.wr_data_count(fifo_wr_data_count),
    .sleep(1'b0),.injectdbiterr(1'b0),.injectsbiterr(1'b0));
endmodule
