`timescale 1ns/1ps
// Explicit cumulative ACK generator. Multiple releases coalesce in counters;
// threshold OR bounded timer flushes sparse traffic. Metadata is held while queued.
// The receiver sees only wire-delivered ACKs, never these local counters.
module credit_return #(
 parameter CONTEXTS=1,TARGET=0,THRESHOLD=32,TIMEOUT=64,
 // A locally accepted cumulative ACK is not proof of end-to-end delivery on
 // a physical or bounded virtual channel.  Re-advertise the same cumulative
 // state periodically; credit_window treats an already received copy as an
 // idempotent duplicate and a lost final copy as the missing positive delta.
 parameter RETRY_TIMEOUT=65536
)(
 input wire clk,rst,input wire release_valid,input wire [15:0] release_cells,
 input wire [2:0] release_context,
 input wire [15:0] expected[0:CONTEXTS-1],
 output reg valid,input wire ready,output reg [fabric_pkg::FW-1:0] frame,
 output wire idle,output reg [31:0] released,sent,output reg [31:0] pending_cells
);
 import fabric_pkg::*;
 reg [31:0] total[0:CONTEXTS-1],advertised[0:CONTEXTS-1],age[0:CONTEXTS-1];
 reg [31:0] retry_age[0:CONTEXTS-1];
 reg [15:0] advertised_expected[0:CONTEXTS-1];
 integer cursor,held;reg [31:0] tick;reg dirty;
 always @* begin
   dirty=valid;pending_cells=0;
   for(integer i=0;i<CONTEXTS;i=i+1) begin
     pending_cells=pending_cells+total[i]-advertised[i];
     if(total[i]!=advertised[i]||expected[i]!=advertised_expected[i]) dirty=1;
   end
 end
 assign idle=!dirty;
 always @(posedge clk) begin
   if(rst) begin valid<=0;frame<=0;cursor<=0;held<=0;released<=0;sent<=0;tick<=0;
      for(integer i=0;i<CONTEXTS;i=i+1) begin
        total[i]<=0;advertised[i]<=0;age[i]<=0;retry_age[i]<=0;
        advertised_expected[i]<=expected[i];
      end
   end else begin
     tick<=tick+1;
     if(release_valid) begin
       total[release_context]<=total[release_context]+release_cells;
       released<=released+release_cells;
     end
     for(integer i=0;i<CONTEXTS;i=i+1) begin
       if(total[i]!=advertised[i]||expected[i]!=advertised_expected[i]) age[i]<=age[i]+1;
       else age[i]<=0;
        if(retry_age[i]<RETRY_TIMEOUT) retry_age[i]<=retry_age[i]+1'b1;
     end
     if(!valid) begin
       if((total[cursor]-advertised[cursor]>=THRESHOLD)||
           ((total[cursor]!=advertised[cursor]||expected[cursor]!=advertised_expected[cursor])&&age[cursor]>=TIMEOUT)||
           retry_age[cursor]>=RETRY_TIMEOUT) begin
         valid<=1;held<=cursor;frame<=control_frame(1,TARGET,cursor,total[cursor],expected[cursor],tick);
       end else cursor<=(cursor+1)%CONTEXTS;
     end else if(ready) begin
       valid<=0;sent<=sent+1;advertised[held]<=frame[31:0];advertised_expected[held]<=frame[47:32];
        age[held]<=0;retry_age[held]<=0;cursor<=(held+1)%CONTEXTS;
     end
   end
 end
`ifndef SYNTHESIS
 initial if(RETRY_TIMEOUT<=TIMEOUT) $fatal(1,"RETRY_TIMEOUT must exceed dirty ACK TIMEOUT");
`endif
endmodule
