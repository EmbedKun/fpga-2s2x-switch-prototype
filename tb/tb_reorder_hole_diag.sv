`timescale 1ns/1ps
module tb_reorder_hole_diag;
  import fabric_pkg::*;
  reg clk=0,rst=1; always #5 clk=~clk;
  reg iv=0,cv=0; wire ir,cr,ov,initialized,empty,read_idle,fault;
  reg [FW-1:0] id=0; wire [FW-1:0] od;
  wire [0:0] hv; wire [MW-1:0] hm[0:0]; wire [31:0] used[0:0]; wire [15:0] expected[0:0];
  wire [31:0] holes,hole_events,hole_max_age;

  packet_bank #(.CELLS(64),.QUEUES(1),.REORDER(1),.WINDOW(8)) dut(
    .clk(clk),.rst(rst),.initial_seq(16'd0),.iv(iv),.ir(ir),.id(id),.iq(1'b0),
    .hv(hv),.hm(hm),.cv(cv),.cr(cr),.cq(1'b0),.ov(ov),.ready(1'b1),
    .unused(1'b0),.od(od),.initialized(initialized),.empty(empty),.read_idle(read_idle),
    .used(used),.expected(expected),.fault(fault),.reorder_hole_cycles(holes),
    .reorder_hole_events(hole_events),.reorder_hole_max_age(hole_max_age));

  task automatic send_seq(input integer seq,input integer packet_id);
    meta_t m;
    begin
      m=make_meta(0,0,0,0,32,packet_id,0);m[79:64]=seq;
      @(negedge clk);id={m,1'b1,32'hffff_ffff,pattern(m,0)};iv=1;
      @(posedge clk);while(!ir) @(posedge clk);
      @(negedge clk);iv=0;
    end
  endtask
  task automatic drain_one;
    begin
      wait(hv[0]);@(negedge clk);cv=1;@(posedge clk);while(!cr) @(posedge clk);
      @(negedge clk);cv=0;wait(ov&&od[288]);@(posedge clk);
    end
  endtask

  initial begin
    repeat(4) @(posedge clk);rst=0;wait(initialized);
    // Sequence 1 is complete while expected sequence 0 is absent.
    send_seq(1,32'h101);repeat(12) @(posedge clk);
    if(hole_events!=1||holes==0||hole_max_age==0)
      $fatal(1,"hole not observed cycles=%0d events=%0d max=%0d",holes,hole_events,hole_max_age);
    send_seq(0,32'h100);drain_one();drain_one();repeat(12) @(posedge clk);
    if(fault||expected[0]!=2||hole_events!=1)
      $fatal(1,"hole recovery failed fault=%b expected=%0d events=%0d",fault,expected[0],hole_events);
    $display("REORDER_HOLE_DIAG_PASS cycles=%0d events=%0d max_age=%0d",holes,hole_events,hole_max_age);
    $finish;
  end
endmodule
