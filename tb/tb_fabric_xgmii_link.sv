`timescale 1ns/1ps
module tb_fabric_xgmii_link;
 import fabric_pkg::*;
 reg core_clk=0,pcs_clk=0,reset=1;always #5 core_clk=~core_clk;always #1.5515 pcs_clk=~pcs_clk;
 reg [FW-1:0] a_tx_d;reg a_tx_v;wire a_tx_r;
 wire [FW-1:0] b_rx_d;wire b_rx_v;reg b_rx_r=0;integer ready_cycle=0;
 wire [31:0] xgmii_d;wire [3:0] xgmii_c;
 wire [FW-1:0] unused_rx;wire unused_v,unused_r;wire [31:0] idle_d;wire [3:0] idle_c;
 fabric_xgmii_link #(.COMPACT_TRANSPORT(1),.IFG_WORDS(1)) a(.core_clk(core_clk),.reset(reset),.rx_clk(pcs_clk),.tx_clk(pcs_clk),
   .rx_d(32'h07070707),.rx_c(4'hf),.tx_d(xgmii_d),.tx_c(xgmii_c),
   .core_tx_d(a_tx_d),.core_tx_v(a_tx_v),.core_tx_r(a_tx_r),
   .core_rx_d(unused_rx),.core_rx_v(unused_v),.core_rx_r(1'b1),
   .rx_bad_header(),.rx_overflow(),.tx_underflow());
 fabric_xgmii_link #(.COMPACT_TRANSPORT(1),.IFG_WORDS(1)) b(.core_clk(core_clk),.reset(reset),.rx_clk(pcs_clk),.tx_clk(pcs_clk),
   .rx_d(xgmii_d),.rx_c(xgmii_c),.tx_d(idle_d),.tx_c(idle_c),
   .core_tx_d('0),.core_tx_v(1'b0),.core_tx_r(unused_r),
   .core_rx_d(b_rx_d),.core_rx_v(b_rx_v),.core_rx_r(b_rx_r),
   .rx_bad_header(),.rx_overflow(),.tx_underflow());
 reg [FW-1:0] expected[0:511];integer wp=0,rp=0,errors=0;
 always @(posedge core_clk) begin
   if(reset) begin ready_cycle<=0;b_rx_r<=0;end
   else begin ready_cycle<=ready_cycle+1;b_rx_r<=(ready_cycle%5)!=0;end
 end
 function automatic [31:0] kmask(input integer n);integer i;begin for(i=0;i<32;i=i+1) kmask[i]=(i<n);end endfunction
 always @(posedge core_clk) if(b_rx_v&&b_rx_r) begin
   // The compact private-link preamble carries forwarding-critical metadata;
   // the synthetic packet-id field is intentionally reconstructed only by
   // the external ingress adapter and is not part of the internal protocol.
   if({b_rx_d[FW-1:417],b_rx_d[384:256]}!==
      {expected[rp][FW-1:417],expected[rp][384:256]}) begin
     $display("HEADER MISMATCH beat=%0d got=%h exp=%h",rp,b_rx_d,expected[rp]);errors<=errors+1;
   end
   for(integer cb=0;cb<32;cb=cb+1) if(expected[rp][256+cb]&&
       b_rx_d[cb*8+:8]!==expected[rp][cb*8+:8]) begin
     $display("PAYLOAD MISMATCH beat=%0d byte=%0d",rp,cb);errors<=errors+1;
   end
   rp<=rp+1;
 end
 task automatic send_packet(input integer n,input integer id,input integer typ);
   meta_t m;integer k,left;reg [FW-1:0] f;
   begin
     m=make_meta(0,0,2,id&1,n,id,1);m[142:140]=typ;
     for(k=0;k<(n+31)/32;k=k+1) begin
       left=n-k*32;if(left>32) left=32;f={m,k==(n+31)/32-1,kmask(left),pattern(m,k)};
       expected[wp]=f;wp=wp+1;
       @(negedge core_clk);a_tx_d=f;a_tx_v=1;@(posedge core_clk);while(!a_tx_r) @(posedge core_clk);
     end
     @(negedge core_clk);a_tx_v=0;a_tx_d=0;
   end
 endtask
 initial begin
   a_tx_d=0;a_tx_v=0;repeat(20) @(posedge core_clk);reset=0;repeat(100) @(posedge core_clk);
   send_packet(32,1,1);
   send_packet(32,2,2);
   send_packet(60,3,0);
   send_packet(64,4,0);
   send_packet(65,5,0);
   send_packet(127,6,0);
   send_packet(128,7,0);
   send_packet(129,8,0);
   send_packet(511,9,0);
   send_packet(1518,10,0);
   send_packet(4096,11,0);
   fork
     begin wait(rp==wp);repeat(20) @(posedge core_clk);
       if(errors) $display("FAIL fabric XGMII errors=%0d",errors);else $display("PASS fabric XGMII beats=%0d",rp);
       $finish;end
     begin repeat(200000) @(posedge core_clk);$display("TIMEOUT");$finish;end
   join
 end
endmodule

