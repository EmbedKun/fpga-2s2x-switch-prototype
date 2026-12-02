`timescale 1ns/1ps

// Remove the 32-byte physical-link transport header and restore the exact
// fabric metadata.  Malformed headers are consumed and counted but never
// admitted to a switch buffer.
module fabric_link_decap(
  input  wire clk,input wire rst,
  input  wire [fabric_pkg::FW-1:0] s_frame,input wire s_valid,output wire s_ready,
  output wire [fabric_pkg::FW-1:0] m_frame,output wire m_valid,input wire m_ready,
  output reg [31:0] good_packets,output reg [31:0] bad_headers,
  output reg bad_header_sticky
);
  import fabric_pkg::*;
  localparam WAIT_HEADER=0,PASS_PACKET=1,DROP_PACKET=2;
  reg [1:0] state;
  reg [MW-1:0] saved_meta;
  wire [255:0] d=s_frame[255:0];
  wire [15:0] wire_len={d[119:112],d[127:120]};
  wire [15:0] original_len=d[223:208];
  wire [MW-1:0] header_meta={d[192+:1],d[191:128],d[111:32]};

  function automatic [31:0] header_check(input [MW-1:0] meta,input [15:0] n);
    reg [31:0] v; integer i;
    begin
      v=32'h57533232^{16'h0000,n};
      for(i=0;i<MW;i=i+32) v=v^(meta>>i);
      header_check=v;
    end
  endfunction
  wire header_ok=s_frame[288]==1'b0 && s_frame[287:256]==32'hffff_ffff &&
                 d[31:0]==32'h32325357 && d[207:200]==8'h01 &&
                 wire_len==original_len+16'd32 && plen(header_meta)==original_len &&
                 d[255:224]==header_check(header_meta,wire_len);

  assign s_ready=(state==WAIT_HEADER)||(state==DROP_PACKET)||m_ready;
  assign m_valid=(state==PASS_PACKET)&&s_valid;
  assign m_frame={saved_meta,s_frame[288:0]};
  always @(posedge clk) begin
    if(rst) begin
      state<=WAIT_HEADER;saved_meta<='0;good_packets<=0;bad_headers<=0;
      bad_header_sticky<=0;
    end else if(s_valid&&s_ready) begin
      case(state)
        WAIT_HEADER: if(header_ok) begin saved_meta<=header_meta;state<=PASS_PACKET;end
          else begin
            bad_headers<=bad_headers+1'b1;bad_header_sticky<=1;
            state<=s_frame[288]?WAIT_HEADER:DROP_PACKET;
          end
        PASS_PACKET: if(s_frame[288]) begin good_packets<=good_packets+1'b1;state<=WAIT_HEADER;end
        DROP_PACKET: if(s_frame[288]) state<=WAIT_HEADER;
        default: state<=WAIT_HEADER;
      endcase
    end
  end
endmodule

