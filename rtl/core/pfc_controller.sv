`timescale 1ns/1ps
// Scheme 2.2 destination-GTP x COS broadcast (NOT an IEEE 802.1Qbb MAC frame).
// Coalesced level snapshots, ordered reliable channel, periodic state refresh.
module pfc_controller #(
  parameter SID=0,HIGH=128,LOW=64,GLOBAL_HIGH=512,GLOBAL_LOW=256,REFRESH=1024
)(
  input wire clk,rst,input wire [31:0] occupancy[0:3],
  output reg [3:0] pause_state,
  output wire msg_valid,input wire msg_ready,output wire [23:0] msg,
  output reg [31:0] pause_events,resume_events,sent_messages
);
  reg [3:0] local_pause,advertised;reg global_pause;
  reg [1:0] cursor;reg [15:0] version;reg [31:0] timer;
  reg pending;reg [23:0] pending_msg;
  integer q,total;reg [3:0] effective;
  assign msg_valid=pending;assign msg=pending_msg;
  always @* begin
    total=occupancy[0]+occupancy[1]+occupancy[2]+occupancy[3];
    effective=local_pause|{4{global_pause}};
  end
  always @(posedge clk) begin
    if(rst) begin
      local_pause<=0;global_pause<=0;pause_state<=0;advertised<=0;
      cursor<=0;version<=0;timer<=0;pending<=0;pending_msg<=0;
      pause_events<=0;resume_events<=0;sent_messages<=0;
    end else begin
      for(q=0;q<4;q=q+1) begin
        if(occupancy[q]>=HIGH) local_pause[q]<=1;
        else if(occupancy[q]<=LOW) local_pause[q]<=0;
      end
      if(total>=GLOBAL_HIGH) global_pause<=1;
      else if(total<=GLOBAL_LOW) global_pause<=0;
      pause_state<=effective;
      if(|(effective&~pause_state)) pause_events<=pause_events+1'b1;
      if(|(~effective&pause_state)) resume_events<=resume_events+1'b1;
      if(timer<REFRESH) timer<=timer+1'b1;
      if(!pending) begin
        if(advertised[cursor]!=effective[cursor]||timer==REFRESH) begin
          pending<=1;pending_msg<={version,4'b0,(SID!=0),cursor,effective[cursor]};
          version<=version+1'b1;
        end else cursor<=cursor+1'b1;
      end else if(msg_ready) begin
        pending<=0;advertised[pending_msg[2:1]]<=pending_msg[0];
        cursor<=cursor+1'b1;sent_messages<=sent_messages+1'b1;
        // After a refresh round, continue scanning changes; no lost edges under backpressure.
        if(cursor==3) timer<=0;
      end
    end
  end
endmodule
