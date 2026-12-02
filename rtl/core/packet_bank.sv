`timescale 1ns/1ps
// Packed-stream facade. Whole-packet admission is used on locally owned queues;
// fabric ingress is instead protected by the receiver's CBFC reservation ledger.
module packet_bank #(
  parameter CELLS=128,QUEUES=1,REORDER=0,WINDOW=256,ADMIT=0,
  parameter QW=(QUEUES<2?1:$clog2(QUEUES))
)(
  input wire clk,rst,input wire [15:0] initial_seq,
  input wire iv,output wire ir,input wire [fabric_pkg::FW-1:0] id,
  input wire [QW-1:0] iq,
  output wire [QUEUES-1:0] hv,output wire [fabric_pkg::MW-1:0] hm[0:QUEUES-1],
  input wire cv,output wire cr,input wire [QW-1:0] cq,
  output wire ov,input wire ready,input wire [0:0] unused,
  output wire [fabric_pkg::FW-1:0] od,
  output wire initialized,empty,read_idle,output wire [31:0] free_cells,
  output wire [31:0] used[0:QUEUES-1],output wire [15:0] expected[0:QUEUES-1],
  output wire rc,rp,output wire [fabric_pkg::MW-1:0] rm,
  output wire [31:0] accepted,released,highwater,output wire fault,
  output wire [5:0] fault_reason,
  output wire [31:0] reorder_hole_cycles,reorder_hole_events,reorder_hole_max_age
);
  import fabric_pkg::*;
  wire sr,allow;reg active;
  wire [$clog2(CELLS):0] fc;
  assign free_cells=fc;
  assign allow=!ADMIT||active||fc>=cells(id[FW-1:289]);
  assign ir=sr&&allow;
  always @(posedge clk) if(rst) active<=0;else if(iv&&ir) active<=!id[288];
  cell_store #(.CELLS(CELLS),.QUEUES(QUEUES),.REORDER(REORDER),.WINDOW(WINDOW)) pool(
    .clk(clk),.rst(rst),.initial_seq(initial_seq),
    .s_valid(iv&&allow),.s_ready(sr),.s_data(id[255:0]),.s_keep(id[287:256]),
    .s_last(id[288]),.s_meta(id[FW-1:289]),.s_queue(iq),.head_valid(hv),.head_meta(hm),
    .cmd_valid(cv),.cmd_ready(cr),.cmd_queue(cq),.m_valid(ov),.m_ready(ready),
    .m_data(od[255:0]),.m_keep(od[287:256]),.m_last(od[288]),.m_meta(od[FW-1:289]),
    .initialized(initialized),.empty(empty),.read_idle(read_idle),.free_count_out(fc),.used_by_queue(used),
    .expected_out(expected),.release_cell(rc),.release_packet(rp),.release_meta(rm),
    .accepted(accepted),.released(released),.highwater(highwater),.fault(fault),
    .fault_reason(fault_reason),.reorder_hole_cycles(reorder_hole_cycles),
    .reorder_hole_events(reorder_hole_events),.reorder_hole_max_age(reorder_hole_max_age));
endmodule
