`timescale 1ns/1ps
// S-side: a rolling CBFC window, NOT a per-packet request/grant transaction.
module credit_sender #(parameter PATH=0,INITIAL=2016)(
 input wire clk,rst,input wire [15:0] initial_seq,
 input wire [1:0] head_valid,input wire [fabric_pkg::MW-1:0] head_meta[0:1],
 output reg [1:0] cmd_valid,input wire [1:0] cmd_ready,
 input wire [1:0] data_valid,output reg [1:0] data_ready,input wire [fabric_pkg::FW-1:0] data_frame[0:1],
 input wire ack_valid,input wire [fabric_pkg::FW-1:0] ack_frame,
 output wire seq_fire,output wire [2:0] seq_context,input wire [15:0] seq_value,
 output wire m_valid,input wire m_ready,output wire [fabric_pkg::FW-1:0] m_frame,
 output wire idle,output wire fault,output wire [31:0] credit,
 output reg [31:0] credit_stalls,output wire [31:0] consumed,restored,
 output wire [31:0] rtt_last,rtt_max,rtt_samples
);
 import fabric_pkg::*;
 reg [1:0] state;reg owner,rr;reg [MW-1:0] held;
 reg choice,found,waiting;integer p;
 wire [31:0] avail[0:0];wire [15:0] exp[0:0];wire wf;
 wire take=state==1&&cmd_ready[owner];
 credit_window #(.INITIAL(INITIAL)) window(.clk(clk),.rst(rst),.initial_seq(initial_seq),
   .debit(take),.debit_context(3'b0),.debit_cells(16'(cbfc_cells(held))),.ack_valid(ack_valid),.ack_frame(ack_frame),
   .available(avail),.expected(exp),.consumed(consumed),.restored(restored),.fault(wf),
   .rtt_last(rtt_last),.rtt_max(rtt_max),.rtt_samples(rtt_samples));
 assign credit=avail[0];assign fault=wf;
 always @* begin
   found=0;choice=rr;waiting=0;
   for(integer i=0;i<2;i=i+1) begin
     p=(rr+i)%2;
     if(head_valid[p]&&head_meta[p][144]==PATH) begin
       if(avail[0]<cbfc_cells(head_meta[p])) waiting=1;
       else if(!found) begin found=1;choice=p;end
     end
   end
   cmd_valid=0;data_ready=0;
   if(state==1) cmd_valid[owner]=1;
   if(state==2) data_ready[owner]=m_ready;
 end
 assign seq_fire=take;assign seq_context=qid8(held);
 assign m_valid=state==2&&data_valid[owner];assign m_frame={held,data_frame[owner][288:0]};
 assign idle=state==0;
 always @(posedge clk) begin
   if(rst) begin state<=0;owner<=0;rr<=0;held<=0;credit_stalls<=0;end
   else begin
     if(state==0&&waiting) credit_stalls<=credit_stalls+1;
     case(state)
       0:if(found) begin held<=head_meta[choice];owner<=choice;state<=1;end
       1:if(take) begin held[79:64]<=seq_value;state<=2;end
       2:if(m_valid&&m_ready&&m_frame[288]) begin state<=0;rr<=!owner;end
       default:state<=0;
     endcase
   end
 end
endmodule
