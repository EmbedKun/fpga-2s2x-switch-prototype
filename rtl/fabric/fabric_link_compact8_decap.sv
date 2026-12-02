`timescale 1ns/1ps

// Remove the compact eight-byte private-fabric header.  Ethernet MAC padding
// is ignored using the original logical length carried in the header.
module fabric_link_compact8_decap(
  input  wire clk,
  input  wire rst,
  input  wire [fabric_pkg::FW-1:0] s_frame,
  input  wire s_valid,
  output wire s_ready,
  output wire [fabric_pkg::FW-1:0] m_frame,
  output wire m_valid,
  input  wire m_ready,
  output reg [31:0] good_packets,
  output reg [31:0] bad_headers,
  output reg bad_header_sticky
);
  import fabric_pkg::*;
  localparam ST_HEADER=2'd0, ST_STREAM=2'd1, ST_DRAIN=2'd2, ST_TAIL=2'd3;
  reg [1:0] state;
  reg [191:0] carry;
  reg [15:0] remaining;
  reg [MW-1:0] saved_meta;
  reg [4:0] tail_bytes;
  reg [FW-1:0] out_frame;
  reg out_valid;

  function automatic integer keep_count(input [31:0] keep);
    integer i;
    begin keep_count=0;for(i=0;i<32;i=i+1) keep_count=keep_count+keep[i];end
  endfunction
  function automatic [31:0] keep_n(input integer n);
    integer i;
    begin keep_n='0;for(i=0;i<32;i=i+1) keep_n[i]=(i<n);end
  endfunction
  function automatic [4:0] compact_check(input [47:0] h);
    reg [4:0] v;
    integer i;
    begin v=0;for(i=5;i<48;i=i+1) v[i%5]=v[i%5]^h[i];compact_check=v;end
  endfunction
  function automatic [MW-1:0] decode_meta(input [47:0] h);
    reg [MW-1:0] d;
    begin
      d=make_meta(h[37],h[36],h[40:39],h[38],{2'b0,h[18:5]},32'd0,h[35]);
      d[142:140]=h[43:41];
      d[79:64]=h[34:19];
      decode_meta=d;
    end
  endfunction

  wire [255:0] sd=s_frame[255:0];
  wire [31:0] sk=s_frame[287:256];
  wire sl=s_frame[288];
  wire [47:0] hdr=sd[47:0];
  wire header_ok=(sd[63:48]==16'hc35a)&&(hdr[47:44]==4'ha)&&
                 (hdr[4:0]==compact_check(hdr))&&(hdr[18:5]>=14'd32);
  wire output_slot=!out_valid||m_ready;
  assign s_ready=output_slot&&(state!=ST_TAIL);
  assign m_frame=out_frame;
  assign m_valid=out_valid;

  integer in_bytes;
  integer take_bytes;
  integer first_payload;
  reg [255:0] assembled;
  always @* begin
    in_bytes=keep_count(sk);
    first_payload=(in_bytes>8)?in_bytes-8:0;
    if(first_payload>24) first_payload=24;
    take_bytes=(remaining>24)?remaining-24:0;
    if(take_bytes>8) take_bytes=8;
    assembled={sd[63:0],carry};
  end

  always @(posedge clk) begin
    if(rst) begin
      state<=ST_HEADER;
      carry<=0;
      remaining<=0;
      saved_meta<=0;
      tail_bytes<=0;
      out_frame<=0;
      out_valid<=0;
      good_packets<=0;
      bad_headers<=0;
      bad_header_sticky<=0;
    end else begin
      if(out_valid&&m_ready) out_valid<=0;
      if(state==ST_TAIL&&output_slot) begin
        out_frame<={saved_meta,1'b1,keep_n(tail_bytes),{64'd0,carry}};
        out_valid<=1'b1;
        good_packets<=good_packets+1'b1;
        state<=ST_HEADER;
        remaining<=0;
      end else if(s_valid&&s_ready) begin
        case(state)
          ST_HEADER: begin
            if(!header_ok||first_payload<24||sl) begin
              bad_headers<=bad_headers+1'b1;
              bad_header_sticky<=1'b1;
              state<=sl?ST_HEADER:ST_DRAIN;
            end else begin
              carry<=sd[255:64];
              // Total logical bytes still to be emitted.  The first 24 are
              // already in carry; the following beat supplies up to eight
              // bytes to complete a 32-byte fabric word.
              remaining<={2'b0,hdr[18:5]};
              saved_meta<=decode_meta(hdr);
              state<=ST_STREAM;
            end
          end
          ST_STREAM: begin
            if(remaining<=32) begin
              out_frame<={saved_meta,1'b1,keep_n(remaining),assembled};
              out_valid<=1'b1;
              good_packets<=good_packets+1'b1;
              state<=sl?ST_HEADER:ST_DRAIN;
              remaining<=0;
            end else begin
              out_frame<={saved_meta,1'b0,32'hffff_ffff,assembled};
              out_valid<=1'b1;
              carry<=sd[255:64];
              remaining<=remaining-16'd32;
              if(sl) begin
                // The final AXI beat can complete one 32-byte output and
                // still leave 1..24 logical bytes in its upper portion.
                // Emit that residual word without waiting for another beat.
                tail_bytes<=remaining-16'd32;
                state<=ST_TAIL;
              end
            end
          end
          default: if(sl) state<=ST_HEADER;
        endcase
      end
    end
  end
endmodule
