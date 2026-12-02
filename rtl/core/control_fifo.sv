`timescale 1ns/1ps
module control_fifo #(parameter DEPTH=16)(
 input wire clk,rst,iv,output wire ir,input wire [fabric_pkg::FW-1:0] id,
 output wire ov,input wire ready,output wire [fabric_pkg::FW-1:0] od,
 output wire empty,output wire [31:0] occupancy
);
 localparam AW=$clog2(DEPTH);reg [fabric_pkg::FW-1:0] mem[0:DEPTH-1];
 reg [AW-1:0] wr,rd;integer count;
 assign ir=count<DEPTH;assign ov=count!=0;assign od=mem[rd];assign empty=count==0;assign occupancy=count;
 always @(posedge clk) begin
   if(rst) begin wr<=0;rd<=0;count<=0;end
   else begin
     if(iv&&ir) begin mem[wr]<=id;wr<=wr+1'b1;end
     if(ov&&ready) rd<=rd+1'b1;
     case({iv&&ir,ov&&ready}) 2'b10:count<=count+1;2'b01:count<=count-1;default:;endcase
   end
 end
endmodule
