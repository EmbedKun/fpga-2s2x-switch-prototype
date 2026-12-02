`timescale 1ns/1ps
// Store-and-forward RX elasticity. The wire cannot be backpressured.
// Reserve a whole frame on its first beat; overflow discards the WHOLE frame.
module wire_rx_fifo #(parameter DEPTH=512)(
 input wire clk,rst,iv,input wire [fabric_pkg::FW-1:0] id,
 output wire ov,input wire ready,output wire [fabric_pkg::FW-1:0] od,
 output wire empty,output reg [31:0] dropped,highwater,output reg fault
);
 import fabric_pkg::*;
 localparam AW=$clog2(DEPTH);
 reg [FW-1:0] mem[0:DEPTH-1];reg [AW-1:0] wr,rd;
 integer occupied,committed,frame_beats;reg active,discard;
 wire first=!active;wire drop_now=first?(DEPTH-occupied<beats(id[FW-1:289])):discard;
 wire push=iv&&!drop_now,pop=ov&&ready;
 assign ov=committed>0;assign od=mem[rd];assign empty=occupied==0&&!active;
 integer reserve_add,commit_add;
 always @* begin
   reserve_add=(iv&&first&&!drop_now)?beats(id[FW-1:289]):0;
   commit_add=(push&&id[288])?(first?1:frame_beats+1):0;
 end
 always @(posedge clk) begin
   if(rst) begin wr<=0;rd<=0;occupied<=0;committed<=0;frame_beats<=0;active<=0;discard<=0;dropped<=0;highwater<=0;fault<=0;end
   else begin
     occupied<=occupied+reserve_add-pop;committed<=committed+commit_add-pop;
     if(occupied+reserve_add-pop>highwater) highwater<=occupied+reserve_add-pop;
     if(iv) begin
       active<=!id[288];discard<=drop_now;
       frame_beats<=id[288]?0:(first?1:frame_beats+1);
       if(first&&drop_now) dropped<=dropped+1;
       if(push) begin mem[wr]<=id;wr<=wr+1'b1;end
       if(id[288]&&!drop_now&&(first?1:frame_beats+1)!=beats(id[FW-1:289])) fault<=1;
     end
     if(pop) rd<=rd+1'b1;
     if(occupied<0||occupied>DEPTH||committed<0||committed>occupied) fault<=1;
   end
 end
endmodule
