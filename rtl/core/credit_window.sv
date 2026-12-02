`timescale 1ns/1ps
// Rolling transmit credit, one counter per context. Cumulative ACK makes exact
// duplicate delivery idempotent. Reset must be coordinated; epoch 1 is checked.
module credit_window #(parameter CONTEXTS=1,INITIAL=2048,SHARED=0)(
 input wire clk,rst,input wire [15:0] initial_seq,
 input wire debit,input wire [2:0] debit_context,input wire [15:0] debit_cells,
 input wire ack_valid,input wire [fabric_pkg::FW-1:0] ack_frame,
 output reg [31:0] available[0:CONTEXTS-1],output reg [15:0] expected[0:CONTEXTS-1],
 output reg [31:0] consumed,restored,acks,duplicates,output reg fault,
 // Feedback RTT is measured in clk cycles.  A sample starts when a previously
 // idle credit window first debits cells and ends at the first positive
 // cumulative ACK.  ACK threshold/timeout delay is deliberately included:
 // this is the latency seen by the sender, rather than bare wire latency.
 output reg [31:0] rtt_last,rtt_max,rtt_samples
);
 reg [31:0] last[0:CONTEXTS-1];
 reg [31:0] shared_available;
 reg [31:0] tick,rtt_epoch_start;
 reg rtt_epoch_active;
 integer context_id;reg [31:0] delta;integer next_shared,next_outstanding;
 always @* begin context_id=ack_frame[55:48];delta=0;if(context_id<CONTEXTS) delta=ack_frame[31:0]-last[context_id];end
 wire legal_ack=ack_valid&&context_id<CONTEXTS&&ack_frame[103:88]==1&&delta<=INITIAL;
 always @(posedge clk) begin
   if(rst) begin consumed<=0;restored<=0;acks<=0;duplicates<=0;fault<=0;
     tick<=0;rtt_epoch_start<=0;rtt_epoch_active<=0;
     rtt_last<=0;rtt_max<=0;rtt_samples<=0;
     shared_available<=INITIAL;
     for(integer i=0;i<CONTEXTS;i=i+1) begin available[i]<=INITIAL;last[i]<=0;expected[i]<=initial_seq;end
   end else begin
     tick<=tick+1'b1;
     // Use the cumulative cell ledger to decide whether this ACK closes the
     // outstanding epoch.  The counters below are diagnostic-only and never
     // participate in credit admission.
     next_outstanding=consumed-restored+
                      (debit?debit_cells:0)-(legal_ack?delta:0);
     if(legal_ack&&delta!=0&&rtt_epoch_active) begin
       rtt_last<=tick-rtt_epoch_start;
       if(tick-rtt_epoch_start>rtt_max) rtt_max<=tick-rtt_epoch_start;
       rtt_samples<=rtt_samples+1'b1;
     end
     if(next_outstanding<=0) rtt_epoch_active<=0;
     else if(!rtt_epoch_active&&debit) begin
       rtt_epoch_active<=1;rtt_epoch_start<=tick;
     end
     if(SHARED) begin
       next_shared=shared_available+(legal_ack?delta:0)-(debit?debit_cells:0);
       if(next_shared<0||next_shared>INITIAL) fault<=1;
       if(next_shared<0) shared_available<=0;
       else if(next_shared>INITIAL) shared_available<=INITIAL;
       else shared_available<=next_shared;
       for(integer i=0;i<CONTEXTS;i=i+1) begin
         if(next_shared<0) available[i]<=0;
         else if(next_shared>INITIAL) available[i]<=INITIAL;
         else available[i]<=next_shared;
       end
     end else begin
       for(integer i=0;i<CONTEXTS;i=i+1) begin
         available[i]<=available[i]+((legal_ack&&context_id==i)?delta:0)-
                      ((debit&&debit_context==i)?debit_cells:0);
         if(available[i]>INITIAL) fault<=1;
       end
     end
     if(debit) begin
       consumed<=consumed+debit_cells;
       if((SHARED&&shared_available<debit_cells)||
          (!SHARED&&available[debit_context]<debit_cells)) fault<=1;
     end
     if(ack_valid) begin
       acks<=acks+1;
       if(context_id>=CONTEXTS||ack_frame[103:88]!=1||delta>INITIAL) fault<=1;
       else begin
         last[context_id]<=ack_frame[31:0];expected[context_id]<=ack_frame[47:32];
         restored<=restored+delta;if(delta==0) duplicates<=duplicates+1;
       end
     end
   end
 end
endmodule
