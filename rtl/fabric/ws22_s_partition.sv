`timescale 1ns/1ps
module ws22_s_partition #(
  parameter QMU_CELLS=768,REORDER_CELLS=2048,OQ_CELLS=2048,TX_CELLS=256,
  parameter LINK_TX_CELLS=512,
  // Two-plus complete 1518-byte packets are enough for cadence smoothing;
  // long-lived congestion is absorbed by the shared reorder/OQ stores.
  parameter RX_STAGE_CELLS=64,
  parameter X_CREDIT=2560,WINDOW=256,SPRAY_QUANTUM=7196,
  parameter ESC_PORT_QBYTES=64,
  parameter ACK_THRESHOLD=64,ACK_TIMEOUT=512,ACK_RETRY_TIMEOUT=65536,PFC_REFRESH=65536,
  parameter PFC_HIGH=384,PFC_LOW=128,PFC_GLOBAL_HIGH=1280,PFC_GLOBAL_LOW=768
)(
  input wire clk,rst,input wire [15:0] initial_seq,input wire [2:0] spray_mode,
  input wire [7:0] line_cos_paused,
  input wire [3:0] iv,output wire [3:0] ir,input wire [fabric_pkg::FW-1:0] id[0:3],
  output wire [3:0] ov,input wire [3:0] ready,output wire [fabric_pkg::FW-1:0] od[0:3],
  output wire [3:0] link_tx_v,input wire [3:0] link_tx_r,
  output wire [fabric_pkg::FW-1:0] link_tx_d[0:3],
  input wire [3:0] link_rx_v,output wire [3:0] link_rx_r,
  input wire [fabric_pkg::FW-1:0] link_rx_d[0:3],
  output wire initialized,empty,fault,
  output wire [31:0] credit_balance[0:1][0:1],credit_stalls[0:1][0:1],
  output wire [31:0] credit_consumed[0:1][0:1],credit_restored[0:1][0:1],
  output wire [31:0] credit_rtt_last[0:1][0:1],credit_rtt_max[0:1][0:1],credit_rtt_samples[0:1][0:1],
  output wire [31:0] qmu_used[0:1][0:1],qmu_highwater[0:1][0:1],
  output wire [31:0] ack_return_pending[0:1][0:1],ack_return_sent[0:1][0:1],
  output reg [31:0] ack_received[0:1][0:1],
  output wire [31:0] reorder_highwater[0:1],oq_highwater[0:1],
  output wire [31:0] reorder_hole_cycles[0:1],reorder_hole_events[0:1],reorder_hole_max_age[0:1],
  output wire [31:0] pause_events[0:1],resume_events[0:1],
  output wire [3:0] pause_state[0:1]
);
  import fabric_pkg::*;
  wire [1:0] sii,sei,sie,see,sif,sef;
  wire [1:0] sxv[0:1],sxr[0:1];wire [FW-1:0] sxd[0:1][0:1];
  wire [1:0] siv[0:1],sir[0:1];wire [FW-1:0] sid[0:1][0:1];
  wire [1:0] ackv[0:1],ackr[0:1];wire [FW-1:0] ackd[0:1][0:1];
  wire [1:0] recv_ackv[0:1];wire [FW-1:0] recv_ackd[0:1][0:1];
  wire [1:0] pfcv,pfcr;wire [23:0] pfcm[0:1];
  wire [4:0] sidetail[0:1],sedetail[0:1];
  wire [11:0] qfr[0:1];wire [1:0] seq_fire[0:1];
  wire [3:0] link_tx_initialized,link_tx_empty,link_tx_fault;
  wire [3:0] link_rx_initialized,link_rx_empty,link_rx_fault;
  wire [2:0] seq_ctx[0:1][0:1];wire [15:0] seq_val[0:1][0:1];
  assign initialized=(&sii)&&(&sei)&&(&link_tx_initialized)&&(&link_rx_initialized);
  assign empty=(&sie)&&(&see)&&(&link_tx_empty)&&(&link_rx_empty);
  assign fault=(|sif)||(|sef)||(|link_tx_fault)||(|link_rx_fault);
  always @(posedge clk) begin
    if(rst) begin
      for(integer ai=0;ai<2;ai=ai+1)
        for(integer aj=0;aj<2;aj=aj+1) ack_received[ai][aj]<=0;
    end else begin
      for(integer ai=0;ai<2;ai=ai+1)
        for(integer aj=0;aj<2;aj=aj+1)
          if(recv_ackv[ai][aj]) ack_received[ai][aj]<=ack_received[ai][aj]+1'b1;
    end
  end
  genvar s,x;
  generate for(s=0;s<2;s=s+1) begin:S
    wire [FW-1:0] local_id[0:1],local_od[0:1];
    assign local_id[0]=id[s*2];assign local_id[1]=id[s*2+1];
    assign od[s*2]=local_od[0];assign od[s*2+1]=local_od[1];
    s_ingress #(.SID(s),.QMU_CELLS(QMU_CELLS),.SPRAY_QUANTUM(SPRAY_QUANTUM),.X_CREDIT(X_CREDIT)) ingress(
      .clk(clk),.rst(rst),.initial_seq(initial_seq),.spray_mode(spray_mode),
      .iv(iv[s*2+:2]),.ir(ir[s*2+:2]),.id(local_id),.ov(sxv[s]),.ready(sxr[s]),.od(sxd[s]),
      .ackv(recv_ackv[s]),.ackd(recv_ackd[s]),.credit(credit_balance[s]),.credit_stalls(credit_stalls[s]),
      .qmu_used(qmu_used[s]),.qmu_highwater(qmu_highwater[s]),
      .consumed(credit_consumed[s]),.restored(credit_restored[s]),
      .credit_rtt_last(credit_rtt_last[s]),.credit_rtt_max(credit_rtt_max[s]),
      .credit_rtt_samples(credit_rtt_samples[s]),
      .initialized(sii[s]),.empty(sie[s]),.fault(sif[s]),.fault_detail(sidetail[s]),
      .qmu_fault_reason(qfr[s]),.seq_fire(seq_fire[s]),.seq_context(seq_ctx[s]),.seq_value(seq_val[s]));
    s_egress #(.SID(s),.REORDER_CELLS(REORDER_CELLS),.OQ_CELLS(OQ_CELLS),.TX_CELLS(TX_CELLS),
      .WINDOW(WINDOW),.ACK_THRESHOLD(ACK_THRESHOLD),.ACK_TIMEOUT(ACK_TIMEOUT),
      .ACK_RETRY_TIMEOUT(ACK_RETRY_TIMEOUT),
      .PFC_HIGH(PFC_HIGH),.PFC_LOW(PFC_LOW),.PFC_GLOBAL_HIGH(PFC_GLOBAL_HIGH),
      // 64 quarter-bytes/cycle = 12.8 Gb/s of internal scheduler service.
      // The finite TX FIFO and physical 10G PCS still cap the wire at 10G;
      // this modest speedup prevents scheduler/store bubbles from starving it.
      .PFC_GLOBAL_LOW(PFC_GLOBAL_LOW),.PFC_REFRESH(PFC_REFRESH),.PORT_QBYTES(ESC_PORT_QBYTES)) egress(
      .clk(clk),.rst(rst),.shaping(1'b1),.initial_seq(initial_seq),.weight0(4'd1),.weight1(4'd3),
      .line_cos_paused(line_cos_paused[s*4+:4]),.iv(siv[s]),.ir(sir[s]),.id(sid[s]),
      .ackv(ackv[s]),.ackr(ackr[s]),.ackd(ackd[s]),
      .return_pending(ack_return_pending[s]),.return_sent(ack_return_sent[s]),
      .ov(ov[s*2+:2]),.ready(ready[s*2+:2]),.od(local_od),
      .pfcv(pfcv[s]),.pfcr(pfcr[s]),.pfcm(pfcm[s]),.pause_state(pause_state[s]),
      .initialized(sei[s]),.empty(see[s]),.fault(sef[s]),.fault_detail(sedetail[s]),
      .reorder_highwater(reorder_highwater[s]),.oq_highwater(oq_highwater[s]),
      .reorder_hole_cycles(reorder_hole_cycles[s]),.reorder_hole_events(reorder_hole_events[s]),
      .reorder_hole_max_age(reorder_hole_max_age[s]),
      .pause_events(pause_events[s]),.resume_events(resume_events[s]));
    wire [1:0] pfc_lane_ready;
    assign pfcr[s]=&pfc_lane_ready;
    for(x=0;x<2;x=x+1) begin:L
      localparam integer LANE=s*2+x;
      wire p_qv,p_qr;wire [FW-1:0] p_qd;
      wire [FW-1:0] rawp=control_frame(2,x,0,0,0,0);
      wire [FW-1:0] pframe={rawp[FW-1:24],pfcm[s]};
      control_fifo pfcq(.clk(clk),.rst(rst),.iv(pfcv[s]&&pfcr[s]),.ir(pfc_lane_ready[x]),
        .id(pframe),.ov(p_qv),.ready(p_qr),.od(p_qd),.empty());
      wire c_v,c_r;wire [FW-1:0] c_d;wire [1:0] cr;wire [FW-1:0] cd[0:1];
      assign cd[0]=ackd[s][x];assign cd[1]=p_qd;
      stream_arbiter cm(.clk(clk),.rst(rst),.s_valid({p_qv,ackv[s][x]}),.s_ready(cr),
        .s_frame(cd),.m_valid(c_v),.m_ready(c_r),.m_frame(c_d),.source());
      assign ackr[s][x]=cr[0];assign p_qr=cr[1];
      // A finite packet FIFO sits in front of every S->X serializer.  The
      // source QMU/DRR can therefore prepare a short burst at core-memory
      // speed while the physical port drains at exactly 10 Gb/s.  Keep ACK
      // traffic outside this FIFO so it may interleave at packet boundaries
      // instead of waiting behind an entire staged data burst.
      wire data_tx_v,data_tx_r,data_tx_cmd_r;
      wire [FW-1:0] data_tx_d;
      wire [0:0] data_tx_hv;wire [MW-1:0] data_tx_hm[0:0];
      packet_bank #(.CELLS(LINK_TX_CELLS),.ADMIT(1)) link_data_fifo(
        .clk(clk),.rst(rst),.initial_seq(initial_seq),
        .iv(sxv[s][x]),.ir(sxr[s][x]),.id(sxd[s][x]),.iq(1'b0),
        .hv(data_tx_hv),.hm(data_tx_hm),.cv(data_tx_hv[0]),
        .cr(data_tx_cmd_r),.cq(1'b0),.ov(data_tx_v),.ready(data_tx_r),
        .unused(1'b0),.od(data_tx_d),.initialized(link_tx_initialized[LANE]),
        .empty(link_tx_empty[LANE]),.fault(link_tx_fault[LANE]));
      wire [1:0] mr;wire [FW-1:0] md[0:1];
      assign md[0]=data_tx_d;assign md[1]=c_d;
      stream_arbiter dm(.clk(clk),.rst(rst),.s_valid({c_v,data_tx_v}),.s_ready(mr),
        .s_frame(md),.m_valid(link_tx_v[LANE]),.m_ready(link_tx_r[LANE]),
        .m_frame(link_tx_d[LANE]),.source());
      assign data_tx_r=mr[0];assign c_r=mr[1];
      // Repack the PCS receiver's 16-byte/core-cycle cadence into a
      // continuous 32-byte fabric stream before the two X lanes enter the
      // packet-locked reorder arbiter.  This removes the former 12.8-Gb/s
      // aggregate cap per S die without changing packet order or metadata.
      wire raw_data_v,raw_data_r,stage_cmd_r;
      wire [0:0] stage_hv;wire [MW-1:0] stage_hm[0:0];
      assign raw_data_v=link_rx_v[LANE]&&kind(link_rx_d[LANE][FW-1:289])==0;
      packet_bank #(.CELLS(RX_STAGE_CELLS),.ADMIT(1)) rx_stage(
        .clk(clk),.rst(rst),.initial_seq(initial_seq),
        .iv(raw_data_v),.ir(raw_data_r),.id(link_rx_d[LANE]),.iq(1'b0),
        .hv(stage_hv),.hm(stage_hm),.cv(stage_hv[0]),.cr(stage_cmd_r),.cq(1'b0),
        .ov(siv[s][x]),.ready(sir[s][x]),.od(sid[s][x]),.unused(1'b0),
        .initialized(link_rx_initialized[LANE]),.empty(link_rx_empty[LANE]),
        .fault(link_rx_fault[LANE]));
      assign recv_ackv[s][x]=link_rx_v[LANE]&&kind(link_rx_d[LANE][FW-1:289])==1;
      assign recv_ackd[s][x]=link_rx_d[LANE];
      assign link_rx_r[LANE]=(kind(link_rx_d[LANE][FW-1:289])==0)?raw_data_r:1'b1;
    end
  end endgenerate
endmodule

