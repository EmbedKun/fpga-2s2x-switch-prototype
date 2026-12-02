`timescale 1ns/1ps
module tb_fabric_link_codec;
  import fabric_pkg::*;
  reg clk=0,rst=1;always #5 clk=~clk;
  reg [FW-1:0] in_f;reg in_v;wire in_r;
  wire [FW-1:0] wire_f;wire wire_v,wire_r;
  wire [FW-1:0] out_f;wire out_v;reg out_r=1;
  wire [31:0] good,bad;wire sticky;
  fabric_link_encap enc(.clk(clk),.rst(rst),.s_frame(in_f),.s_valid(in_v),.s_ready(in_r),
    .m_frame(wire_f),.m_valid(wire_v),.m_ready(wire_r));
  fabric_link_decap dec(.clk(clk),.rst(rst),.s_frame(wire_f),.s_valid(wire_v),.s_ready(wire_r),
    .m_frame(out_f),.m_valid(out_v),.m_ready(out_r),.good_packets(good),.bad_headers(bad),
    .bad_header_sticky(sticky));
  reg [FW-1:0] expected[0:255];integer wptr=0,rptr=0,errors=0;
  always @(posedge clk) if(out_v&&out_r) begin
    if(out_f!==expected[rptr]) begin
      $display("MISMATCH beat=%0d got=%h exp=%h",rptr,out_f,expected[rptr]);errors<=errors+1;
    end
    rptr<=rptr+1;
  end
  function automatic [31:0] kmask(input integer n);
    integer i;begin for(i=0;i<32;i=i+1) kmask[i]=(i<n);end
  endfunction
  task automatic send_packet(input integer n,input integer id,input integer typ);
    meta_t m;integer b,left;reg [255:0] p;reg [FW-1:0] f;
    begin
      m=make_meta(id&1,0,(id>>1)&3,id&1,n,id,0);m[142:140]=typ;
      for(b=0;b<(n+31)/32;b=b+1) begin
        p=pattern(m,b);left=n-b*32;if(left>32) left=32;
        f={m,(b==(n+31)/32-1),kmask(left),p};expected[wptr]=f;wptr=wptr+1;
        @(negedge clk);in_f=f;in_v=1;
        @(posedge clk);while(!in_r) @(posedge clk);
      end
      @(negedge clk);in_v=0;in_f=0;
    end
  endtask
  initial begin
    in_f=0;in_v=0;repeat(8) @(posedge clk);rst=0;repeat(4) @(posedge clk);
    send_packet(32,1,1);send_packet(64,2,0);send_packet(1518,3,0);
    wait(rptr==wptr);repeat(5) @(posedge clk);
    if(good!=3||bad!=0||sticky||errors!=0) begin
      $display("FAIL codec beats=%0d good=%0d bad=%0d errors=%0d",rptr,good,bad,errors);$finish;
    end
    $display("PASS codec beats=%0d good=%0d bad=%0d",rptr,good,bad);$finish;
  end
endmodule

