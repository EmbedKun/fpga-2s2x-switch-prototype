`timescale 1ns/1ps

// Prepend an eight-byte private-fabric header to a packet without changing
// the 256-bit core interface.  The header carries the routing/ordering fields
// needed by the remote die.  Eight bytes, rather than the old 32-byte WS22
// envelope, keeps the worst-case 64-byte-packet expansion below a 25G S-X
// lane when two external 10G ports concentrate on one K2,2 edge.
module fabric_link_compact8_encap(
  input  wire clk,
  input  wire rst,
  input  wire [fabric_pkg::FW-1:0] s_frame,
  input  wire s_valid,
  output wire s_ready,
  output wire [fabric_pkg::FW-1:0] m_frame,
  output wire m_valid,
  input  wire m_ready
);
  import fabric_pkg::*;
  localparam ST_FIRST=2'd0, ST_STREAM=2'd1, ST_TAIL=2'd2;
  reg [1:0] state;
  reg [63:0] tail_data;
  reg [3:0] tail_bytes;
  reg [MW-1:0] saved_meta;

  function automatic integer keep_count(input [31:0] keep);
    integer i;
    begin
      keep_count=0;
      for(i=0;i<32;i=i+1) keep_count=keep_count+keep[i];
    end
  endfunction

  function automatic [31:0] keep_n(input integer n);
    integer i;
    begin
      keep_n='0;
      for(i=0;i<32;i=i+1) keep_n[i]=(i<n);
    end
  endfunction

  function automatic [47:0] compact_header(input [MW-1:0] meta);
    reg [47:0] h;
    reg [4:0] check;
    integer i;
    begin
      h='0;
      h[47:44]=4'ha;
      h[43:41]=kind(meta);
      h[40:39]=dest(meta);
      h[38]=cosid(meta);
      h[37]=meta[48];
      h[36]=meta[128];
      h[35]=meta[144];
      h[34:19]=meta[79:64];
      h[18:5]=plen(meta);
      check=0;
      for(i=5;i<48;i=i+1) check[i%5]=check[i%5]^h[i];
      h[4:0]=check;
      compact_header=h;
    end
  endfunction

  wire [255:0] sd=s_frame[255:0];
  wire [31:0] sk=s_frame[287:256];
  wire sl=s_frame[288];
  wire [MW-1:0] sm=s_frame[FW-1:289];
  wire [63:0] header={16'hc35a,compact_header(sm)};
  integer nbytes;
  integer first_bytes;
  always @* begin
    nbytes=keep_count(sk);
    first_bytes=(nbytes>24)?24:nbytes;
  end

  reg [FW-1:0] out_frame;
  always @* begin
    out_frame='0;
    case(state)
      ST_FIRST: begin
        out_frame[255:0]={sd[191:0],header};
        out_frame[287:256]=keep_n(8+first_bytes);
        out_frame[288]=sl&&(nbytes<=24);
        out_frame[FW-1:289]=sm;
      end
      ST_STREAM: begin
        out_frame[255:0]={sd[191:0],tail_data};
        out_frame[287:256]=keep_n(8+first_bytes);
        out_frame[288]=sl&&(nbytes<=24);
        out_frame[FW-1:289]=saved_meta;
      end
      default: begin
        out_frame[63:0]=tail_data;
        out_frame[287:256]=keep_n(tail_bytes);
        out_frame[288]=1'b1;
        out_frame[FW-1:289]=saved_meta;
      end
    endcase
  end

  assign m_frame=out_frame;
  assign m_valid=(state==ST_TAIL)?1'b1:s_valid;
  assign s_ready=(state==ST_TAIL)?1'b0:m_ready;

  always @(posedge clk) begin
    if(rst) begin
      state<=ST_FIRST;
      tail_data<=0;
      tail_bytes<=0;
      saved_meta<=0;
    end else if(m_valid&&m_ready) begin
      case(state)
        ST_FIRST: begin
          saved_meta<=sm;
          tail_data<=sd[255:192];
          if(sl) begin
            if(nbytes>24) begin
              tail_bytes<=nbytes-24;
              state<=ST_TAIL;
            end else state<=ST_FIRST;
          end else state<=ST_STREAM;
        end
        ST_STREAM: begin
          tail_data<=sd[255:192];
          if(sl) begin
            if(nbytes>24) begin
              tail_bytes<=nbytes-24;
              state<=ST_TAIL;
            end else state<=ST_FIRST;
          end
        end
        default: state<=ST_FIRST;
      endcase
    end
  end
endmodule
