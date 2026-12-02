`timescale 1ns/1ps
module s_egress #(
  parameter SID=0,REORDER_CELLS=2048,OQ_CELLS=1024,TX_CELLS=128,
  parameter MAX_BYTES=4096,ESC_QUANTUM=4096,WINDOW=256,PFC_HIGH=128,PFC_LOW=64,PFC_GLOBAL_HIGH=512,PFC_GLOBAL_LOW=256,
  ACK_THRESHOLD=8,ACK_TIMEOUT=64,ACK_RETRY_TIMEOUT=65536,
  PFC_REFRESH=1024,PORT_QBYTES=25
)(
  input wire clk,rst,shaping,input wire [15:0] initial_seq,input wire [3:0] weight0,weight1,
  input wire [3:0] line_cos_paused,
  input wire [1:0] iv,output wire [1:0] ir,input wire [fabric_pkg::FW-1:0] id[0:1],
  output wire [1:0] ackv,input wire [1:0] ackr,output wire [fabric_pkg::FW-1:0] ackd[0:1],
  output wire [31:0] return_pending[0:1],return_sent[0:1],
  output wire [1:0] ov,input wire [1:0] ready,output wire [fabric_pkg::FW-1:0] od[0:1],
  output wire pfcv,input wire pfcr,output wire [23:0] pfcm,output wire [3:0] pause_state,
  output wire initialized,empty,fault,output wire [4:0] fault_detail,
  output wire [31:0] reorder_highwater,oq_highwater,accepted,released,
  output wire [31:0] reorder_hole_cycles,reorder_hole_events,reorder_hole_max_age,
  output wire [31:0] pause_events,resume_events,
  output wire [63:0] scheduled_bytes[0:1]
);
  import fabric_pkg::*;
  wire av,ar,plane;wire [FW-1:0] ad;
  stream_arbiter arb(.clk(clk),.rst(rst),.s_valid(iv),.s_ready(ir),.s_frame(id),
    .m_valid(av),.m_ready(ar),.m_frame(ad),.source(plane));
  wire [7:0] hv;wire [MW-1:0] hm[0:7];wire cv,cr,pv,pr,pi,pe,pf,rc,rp;
  wire [2:0] cq;wire [FW-1:0] pd;wire [MW-1:0] rm;
  wire [31:0] freecells,used[0:7];wire [15:0] ex[0:7];
  wire [2:0] iq={ad[337],ad[305],ad[289]};
  packet_bank #(.CELLS(REORDER_CELLS),.QUEUES(8),.REORDER(1),.WINDOW(WINDOW)) reorder(
    .clk(clk),.rst(rst),.initial_seq(initial_seq),.iv(av),.ir(ar),.id(ad),.iq(iq),.hv(hv),.hm(hm),
    .cv(cv),.cr(cr),.cq(cq),.ov(pv),.ready(pr),.unused(1'b0),.od(pd),
    .initialized(pi),.empty(pe),.free_cells(freecells),.used(used),.expected(ex),
    .rc(rc),.rp(rp),.rm(rm),.accepted(accepted),.highwater(reorder_highwater),.fault(pf),
    .reorder_hole_cycles(reorder_hole_cycles),.reorder_hole_events(reorder_hole_events),
    .reorder_hole_max_age(reorder_hole_max_age));
  wire [1:0] ackidle;
  genvar a;
  generate for(a=0;a<2;a=a+1) begin: credit_return_port
    credit_return #(.CONTEXTS(8),.TARGET(a),.THRESHOLD(ACK_THRESHOLD),
      .TIMEOUT(ACK_TIMEOUT),.RETRY_TIMEOUT(ACK_RETRY_TIMEOUT)) ack(
      .clk(clk),.rst(rst),.release_valid(rp&&rm[144]==a),
      .release_cells(16'(cbfc_cells(rm))),.release_context(3'(ctx8(rm))),.expected(ex),
      .valid(ackv[a]),.ready(ackr[a]),.frame(ackd[a]),.idle(ackidle[a]),
      .pending_cells(return_pending[a]),.sent(return_sent[a]));
  end endgenerate
  wire [31:0] oqfree;reg [2:0] rr,choice;reg found;integer k,q;
  always @* begin
    choice=rr;found=0;
    for(k=0;k<8;k=k+1) begin
      q=(rr+k)%8;
      if(!found&&hv[q]&&oqfree>=cells(hm[q])) begin found=1;choice=q;end
    end
  end
  assign cv=found;assign cq=choice;
  always @(posedge clk) if(rst) rr<=0;else if(cv&&cr) rr<=choice+1'b1;
  wire [3:0] ohv;wire [MW-1:0] ohm[0:3];wire ocv,ocr,opv,opr,oi,oe,of,oidle;
  wire [1:0] ocq;wire [FW-1:0] opd;wire [31:0] oused[0:3];
  wire [1:0] oiq={pd[305],pd[289]};
  packet_bank #(.CELLS(OQ_CELLS),.QUEUES(4),.ADMIT(1)) oq(
    .clk(clk),.rst(rst),.initial_seq(initial_seq),.iv(pv),.ir(pr),.id(pd),.iq(oiq),.hv(ohv),.hm(ohm),
    .cv(ocv),.cr(ocr),.cq(ocq),.ov(opv),.ready(opr),.unused(1'b0),.od(opd),
    .initialized(oi),.empty(oe),.read_idle(oidle),.free_cells(oqfree),.used(oused),
    .released(released),.highwater(oq_highwater),.fault(of));
  wire [31:0] txfree[0:1];wire sf;wire [31:0] schedules;
  // A hardware visit carries at least one maximum-sized packet.  A 256-byte
  // software-style quantum required many registered policy turns per packet
  // and left the single shared-memory read port idle long enough to cap two
  // 10G outputs below line rate.  DRR byte fairness is unchanged; only its
  // burst granularity and decision amortization change.
  esc_scheduler #(.QUEUES(4),.IS_OQ(1),.MAX_BYTES(MAX_BYTES),.QUANTUM(ESC_QUANTUM),
    .PORT_QBYTES(PORT_QBYTES),.REGISTER_OUTPUT(1),.USE_GRANTS(0)) esc(
    .clk(clk),.rst(rst),.enable(oidle),.retry(1'b0),.head_valid(ohv),.head_meta(ohm),.paused({4'b0,line_cos_paused}),.output_free(txfree),
    .weight0(weight0),.weight1(weight1),.shaping(shaping),.cmd_valid(ocv),.cmd_ready(ocr),.cmd_queue(ocq),
    .granted_bytes(scheduled_bytes),.grants(schedules),.fault(sf));
  pfc_controller #(.SID(SID),.HIGH(PFC_HIGH),.LOW(PFC_LOW),.GLOBAL_HIGH(PFC_GLOBAL_HIGH),
    .GLOBAL_LOW(PFC_GLOBAL_LOW),.REFRESH(PFC_REFRESH)) pfc(
    .clk(clk),.rst(rst),.occupancy(oused),.pause_state(pause_state),.msg_valid(pfcv),.msg_ready(pfcr),.msg(pfcm),
    .pause_events(pause_events),.resume_events(resume_events));
  wire [1:0] txinready,ti,te,tf;
  assign opr=txinready[opd[305]];
  assign initialized=pi&&oi&&(&ti);assign empty=pe&&oe&&(&te)&&(&ackidle);
  assign fault=pf||sf||of||(|tf);
  assign fault_detail={tf,of,sf,pf};
  genvar g;
  generate for(g=0;g<2;g=g+1) begin: tx
    wire [0:0] hv1;wire [MW-1:0] hm1[0:0];wire cr1;
    packet_bank #(.CELLS(TX_CELLS),.ADMIT(1)) fifo(
      .clk(clk),.rst(rst),.initial_seq(initial_seq),.iv(opv&&opd[305]==g),.ir(txinready[g]),.id(opd),.iq(1'b0),
      .hv(hv1),.hm(hm1),.cv(hv1[0]),.cr(cr1),.cq(1'b0),.ov(ov[g]),.ready(ready[g]),.unused(1'b0),.od(od[g]),
      .initialized(ti[g]),.empty(te[g]),.free_cells(txfree[g]),.fault(tf[g]));
  end endgenerate
endmodule
