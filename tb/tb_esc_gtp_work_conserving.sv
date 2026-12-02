`timescale 1ns/1ps

// Verify the FPGA prototype's token units and the work-conserving GTP fix.
// One permanently backlogged GTP is run against the old 30 quarter-byte/cycle
// bucket and the new 50 quarter-byte/cycle bucket.  The port bucket remains 50
// in both cases, so the new profile can fill but never exceed a 10G port.
module tb_esc_gtp_work_conserving;
  import fabric_pkg::*;

  reg clk=0,rst=1;
  always #5 clk=~clk;

  reg [15:0] hv=16'b1;
  wire [MW-1:0] hm[0:15];
  wire [31:0] output_free[0:1];
  wire old_v,new_v;
  wire [3:0] old_q,new_q;
  wire [63:0] old_bytes[0:1],new_bytes[0:1];
  wire [31:0] old_grants,new_grants;
  wire old_fault,new_fault;

  assign output_free[0]=32'h7fffffff;
  assign output_free[1]=32'h7fffffff;
  genvar q;
  generate for(q=0;q<16;q=q+1) begin: META
    // Only queue zero is active.  All entries are nevertheless well formed.
    assign hm[q]=make_meta(0,0,0,0,1518,q,0);
  end endgenerate

  esc_scheduler #(.PORT_QBYTES(50),.GTP_QBYTES(30),.REGISTER_OUTPUT(1)) old_6g(
    .clk(clk),.rst(rst),.enable(1'b1),.retry(1'b0),.head_valid(hv),.head_meta(hm),
    .paused(8'b0),.output_free(output_free),.weight0(4'd1),.weight1(4'd3),
    .shaping(1'b1),.cmd_valid(old_v),.cmd_ready(1'b1),.cmd_queue(old_q),
    .granted_bytes(old_bytes),.grants(old_grants),.fault(old_fault));

  esc_scheduler #(.PORT_QBYTES(50),.GTP_QBYTES(50),.REGISTER_OUTPUT(1)) new_10g(
    .clk(clk),.rst(rst),.enable(1'b1),.retry(1'b0),.head_valid(hv),.head_meta(hm),
    .paused(8'b0),.output_free(output_free),.weight0(4'd1),.weight1(4'd3),
    .shaping(1'b1),.cmd_valid(new_v),.cmd_ready(1'b1),.cmd_queue(new_q),
    .granted_bytes(new_bytes),.grants(new_grants),.fault(new_fault));

  integer cycles=0,old_packets=0,new_packets=0;
  real old_gbps,new_gbps;
  always @(posedge clk) begin
    if(!rst) begin
      cycles<=cycles+1;
      if(old_v) old_packets<=old_packets+1;
      if(new_v) new_packets<=new_packets+1;
    end
  end

  initial begin
    repeat(20) @(posedge clk);
    rst=0;
    repeat(500000) @(posedge clk);
    old_gbps=(old_packets*1518.0*8.0)/(cycles*10.0);
    new_gbps=(new_packets*1518.0*8.0)/(cycles*10.0);
    $display("ESC_GTP_RATE old_30=%0.3fGbps new_50=%0.3fGbps packets=%0d/%0d",
      old_gbps,new_gbps,old_packets,new_packets);
    if(old_fault||new_fault) $fatal(1,"ESC fault old=%0b new=%0b",old_fault,new_fault);
    if(old_gbps<5.5||old_gbps>6.5) $fatal(1,"old GTP token rate mismatch %0.3f",old_gbps);
    if(new_gbps<9.4||new_gbps>10.1) $fatal(1,"new GTP token rate mismatch %0.3f",new_gbps);
    if(new_gbps<old_gbps*1.55) $fatal(1,"work-conserving gain too small");
    $display("ESC_GTP_WORK_CONSERVING_PASS");
    $finish;
  end
endmodule
