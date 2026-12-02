`timescale 1ns/1ps

// Convert one internal fabric packet into a wire packet.  A fixed 32-byte
// transport header keeps the following payload 32-byte aligned, so no wide
// barrel shifter is required on either FPGA.
module fabric_link_encap(
  input  wire clk,input wire rst,
  input  wire [fabric_pkg::FW-1:0] s_frame,input wire s_valid,output wire s_ready,
  output wire [fabric_pkg::FW-1:0] m_frame,output wire m_valid,input wire m_ready
);
  import fabric_pkg::*;
  localparam IDLE=0,HEADER=1,FIRST=2,STREAM=3;
  reg [1:0] state;
  reg [FW-1:0] first_frame;
  reg [MW-1:0] saved_meta;
  reg [255:0] header_data;

  function automatic [31:0] header_check(input [MW-1:0] meta,input [15:0] wire_len);
    reg [31:0] v; integer i;
    begin
      v=32'h57533232^{16'h0000,wire_len};
      for(i=0;i<MW;i=i+32) v=v^(meta>>i);
      header_check=v;
    end
  endfunction

  // byte 0..3   : magic "WS22"
  // byte 4..13  : meta[79:0]
  // byte 14..15 : total XGMII data bytes (big endian, required by parser)
  // byte 16..24 : meta[144:80]
  // byte 25     : version
  // byte 26..27 : original packet length
  // byte 28..31 : header XOR check
  always @* begin
    header_data='0;
    header_data[31:0]=32'h32325357;
    header_data[111:32]=saved_meta[79:0];
    header_data[119:112]=(plen(saved_meta)+16'd32)>>8;
    header_data[127:120]=plen(saved_meta)+16'd32;
    header_data[199:128]={7'd0,saved_meta[144:80]};
    header_data[207:200]=8'h01;
    header_data[223:208]=plen(saved_meta);
    header_data[255:224]=header_check(saved_meta,plen(saved_meta)+16'd32);
  end

  assign s_ready=(state==IDLE)||(state==STREAM&&m_ready);
  assign m_valid=(state==HEADER)||(state==FIRST)||(state==STREAM&&s_valid);
  assign m_frame=(state==HEADER)?{saved_meta,1'b0,32'hffff_ffff,header_data}:
                 (state==FIRST)?first_frame:s_frame;

  always @(posedge clk) begin
    if(rst) begin state<=IDLE;first_frame<='0;saved_meta<='0;end
    else case(state)
      IDLE: if(s_valid) begin
        first_frame<=s_frame;saved_meta<=s_frame[FW-1:289];state<=HEADER;
      end
      HEADER: if(m_ready) state<=FIRST;
      FIRST: if(m_ready) state<=first_frame[288]?IDLE:STREAM;
      STREAM: if(s_valid&&m_ready&&s_frame[288]) state<=IDLE;
      default: state<=IDLE;
    endcase
  end
endmodule

