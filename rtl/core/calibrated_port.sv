`timescale 1ns/1ps

// One directed physical-like channel.
//
// RATE_Q is expressed in quarter-bytes per core cycle.  At 100 MHz,
// RATE_Q=50 models 12.5 bytes/cycle = 10 Gb/s.  A bounded token accumulator
// preserves the fractional service remainder without the long divider and
// dynamic due-time RAM path used by the first prototype.
//
// Every accepted beat traverses a fixed LATENCY-stage pipeline.  Once a beat
// enters that pipeline the wire cannot be backpressured; the receive FIFOs
// therefore make whole-frame admission decisions and explicitly count drops.
module calibrated_port #(
 parameter RATE_Q=50,LATENCY=3,OVERHEAD_B=0,CONTROL_FREE=0,
 // Retained for source compatibility; fixed latency needs no flight RAM.
 parameter FLIGHT_DEPTH=128,RX_DEPTH=512,CTRL_RX_DEPTH=64,TOKEN_CAP_Q=512
)(
 input wire clk,rst,input wire dv,output wire dr,input wire [fabric_pkg::FW-1:0] dd,
 input wire cv,output wire cr,input wire [fabric_pkg::FW-1:0] cd,
 output wire ov,input wire ready,output wire [fabric_pkg::FW-1:0] od,
 output wire acv,input wire acr,output wire [fabric_pkg::FW-1:0] acd,
 output wire empty,output wire fault,output wire [1:0] fault_detail,
 output wire [31:0] data_drops,control_drops,
 output reg [63:0] data_bytes,control_bytes,wire_bytes,
 output reg [31:0] data_packets,control_packets
);
 import fabric_pkg::*;

 reg locked,owner,first;
 wire choice=locked?owner:cv; // control priority only between complete frames
 wire valid=choice?cv:dv;
 wire [FW-1:0] frame=choice?cd:dd;
 integer bytes,cost_q,token_q,next_token;
 always @* begin
   bytes=0;
   for(integer b=0;b<32;b=b+1) bytes=bytes+frame[256+b];
   // CONTROL_FREE models a cumulative ACK carried in the metadata/preamble
   // of a reverse data frame, or emitted during an otherwise idle reverse
   // link slot.  It is used only by the calibrated architectural model; the
   // physical implementation must provide the corresponding compact codec.
   cost_q=(CONTROL_FREE&&kind(frame[FW-1:289])!=0)?0:
          bytes*4+(first?OVERHEAD_B*4:0);
 end
 wire send=valid&&(token_q>=cost_q);
 assign dr=!choice&&send;
 assign cr= choice&&send;

 reg [LATENCY-1:0] pipe_valid;
 reg [FW-1:0] pipe_data[0:LATENCY-1];
 wire arrive=pipe_valid[LATENCY-1];
 wire [FW-1:0] arrival=pipe_data[LATENCY-1];
 wire is_control=kind(arrival[FW-1:289])!=0;
 wire de,ce,df,cf;
 wire [31:0] dh,ch;
 wire_rx_fifo #(.DEPTH(RX_DEPTH)) data_rx(
   .clk(clk),.rst(rst),.iv(arrive&&!is_control),.id(arrival),
   .ov(ov),.ready(ready),.od(od),.empty(de),.dropped(data_drops),
   .highwater(dh),.fault(df));
 wire_rx_fifo #(.DEPTH(CTRL_RX_DEPTH)) control_rx(
   .clk(clk),.rst(rst),.iv(arrive&&is_control),.id(arrival),
   .ov(acv),.ready(acr),.od(acd),.empty(ce),.dropped(control_drops),
   .highwater(ch),.fault(cf));
 assign empty=~(|pipe_valid)&&de&&ce&&!locked;
 assign fault=df||cf;
 assign fault_detail={cf,df};

 always @(posedge clk) begin
   if(rst) begin
     locked<=0;owner<=0;first<=1;token_q<=TOKEN_CAP_Q;
     pipe_valid<='0;
     data_bytes<=0;control_bytes<=0;wire_bytes<=0;
     data_packets<=0;control_packets<=0;
     for(integer i=0;i<LATENCY;i=i+1) pipe_data[i]<='0;
   end else begin
     // Add and subtract in one registered stage.  Keeping the remainder is
     // what gives the configured exact long-term average rate.
     next_token=token_q+RATE_Q-(send?cost_q:0);
     token_q<=next_token>TOKEN_CAP_Q?TOKEN_CAP_Q:next_token;

     pipe_valid[0]<=send;
     if(send) pipe_data[0]<=frame;
     for(integer i=1;i<LATENCY;i=i+1) begin
       pipe_valid[i]<=pipe_valid[i-1];
       if(pipe_valid[i-1]) pipe_data[i]<=pipe_data[i-1];
     end

     if(valid&&!locked) begin locked<=1;owner<=choice;end
     if(send) begin
       first<=frame[288];
       if(frame[288]) locked<=0;
       wire_bytes<=wire_bytes+bytes+(first?OVERHEAD_B:0);
       if(kind(frame[FW-1:289])==0) begin
         data_bytes<=data_bytes+bytes;
         if(frame[288]) data_packets<=data_packets+1'b1;
       end else begin
         control_bytes<=control_bytes+bytes;
         if(frame[288]) control_packets<=control_packets+1'b1;
       end
     end
   end
 end
`ifndef SYNTHESIS
 initial begin
   if(RATE_Q<=0||LATENCY<1) $fatal(1,"bad port configuration");
   if(TOKEN_CAP_Q<128) $fatal(1,"token cap must hold one full beat");
 end
`endif
endmodule
