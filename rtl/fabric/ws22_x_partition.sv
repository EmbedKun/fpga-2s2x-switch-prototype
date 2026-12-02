`timescale 1ns/1ps
module ws22_x_partition #(
  parameter X_CELLS=16384,TX_CELLS=256,CONTROL_RESERVE=64,REORDER_CELLS=2048,
  // One 1518-byte frame occupies 24 64-byte cells.  Sixty-four cells keep
  // more than two complete MTU frames per lane, which is sufficient to turn
  // the PCS's alternate-cycle beats into a continuous packet drain without
  // spending 32 KiB of distributed pointer storage on every lane.
  parameter RX_STAGE_CELLS=64,
  parameter XS_CREDIT=320,WINDOW=256,ACK_THRESHOLD=64,ACK_TIMEOUT=512,
  parameter ACK_RETRY_TIMEOUT=65536,
  parameter ESC_PORT_QBYTES=64
)(
 input wire clk,rst,input wire [15:0] initial_seq,
 output wire [3:0] link_tx_v,input wire [3:0] link_tx_r,
 output wire [fabric_pkg::FW-1:0] link_tx_d[0:3],
 input wire [3:0] link_rx_v,output wire [3:0] link_rx_r,
 input wire [fabric_pkg::FW-1:0] link_rx_d[0:3],
 output wire initialized,empty,fault,
 output wire [31:0] occupancy[0:1],highwater[0:1],
 output wire [31:0] voq_used[0:1][0:15],voq_highwater[0:1][0:15],
 output wire [31:0] tx_used[0:1][0:1],credit_balance[0:1][0:1],
 output wire [31:0] ack_return_pending[0:1][0:1],ack_return_sent[0:1][0:1],
 output reg [31:0] ack_received[0:1][0:1],
 output wire [31:0] credit_stalls[0:1],
 output wire [31:0] credit_consumed[0:1][0:1],credit_restored[0:1][0:1],
 output wire [31:0] credit_rtt_last[0:1][0:1],credit_rtt_max[0:1][0:1],credit_rtt_samples[0:1][0:1],
 output wire [31:0] esc_idle_no_head[0:1],esc_idle_credit[0:1],esc_idle_pause[0:1],
 output wire [31:0] esc_idle_tx_space[0:1],esc_idle_policy[0:1],esc_prefetch_full[0:1],
 output wire [31:0] pool_read_gap_cycles[0:1],
 output wire [7:0] pause_state[0:1]
);
 import fabric_pkg::*;
 wire [1:0] ini,emp,flt;wire [5:0] detail[0:1];
 wire [3:0] rx_stage_ini,rx_stage_empty,rx_stage_fault;
 assign initialized=(&ini)&&(&rx_stage_ini);
 assign empty=(&emp)&&(&rx_stage_empty);
 assign fault=(|flt)||(|rx_stage_fault);
 genvar x,s;
 generate for(x=0;x<2;x=x+1) begin:X
   wire [1:0] rxv,rxr,xov,xready,cv,cr,av,pv;
   wire [FW-1:0] rxd[0:1],xod[0:1],cd[0:1],ad[0:1];wire [23:0] pm[0:1];
   always @(posedge clk) begin
     if(rst) begin
       for(integer aj=0;aj<2;aj=aj+1) ack_received[x][aj]<=0;
     end else begin
       for(integer aj=0;aj<2;aj=aj+1)
         if(av[aj]) ack_received[x][aj]<=ack_received[x][aj]+1'b1;
     end
   end
   for(s=0;s<2;s=s+1) begin:L
     localparam integer LANE=s*2+x;
     // The 32-bit PCS receiver naturally emits one 16-byte group per core
     // cycle, hence one 32-byte fabric beat every other cycle.  Packet-level
     // arbitration between the two S-facing lanes cannot use the alternate
     // lane during those bubbles.  A per-lane packet FIFO absorbs the sparse
     // cadence and drains a selected packet at one full fabric beat/cycle,
     // allowing the shared X write port to sustain both 10G inputs.
     wire raw_data_v,raw_data_r,stage_cmd_r;
     wire [0:0] stage_hv;wire [MW-1:0] stage_hm[0:0];
     assign raw_data_v=link_rx_v[LANE]&&kind(link_rx_d[LANE][FW-1:289])==0;
     packet_bank #(.CELLS(RX_STAGE_CELLS),.ADMIT(1)) rx_stage(
       .clk(clk),.rst(rst),.initial_seq(initial_seq),
       .iv(raw_data_v),.ir(raw_data_r),.id(link_rx_d[LANE]),.iq(1'b0),
       .hv(stage_hv),.hm(stage_hm),.cv(stage_hv[0]),.cr(stage_cmd_r),.cq(1'b0),
       .ov(rxv[s]),.ready(rxr[s]),.od(rxd[s]),.unused(1'b0),
       .initialized(rx_stage_ini[LANE]),.empty(rx_stage_empty[LANE]),
       .fault(rx_stage_fault[LANE]));
     assign av[s]=link_rx_v[LANE]&&kind(link_rx_d[LANE][FW-1:289])==1;
     assign pv[s]=link_rx_v[LANE]&&kind(link_rx_d[LANE][FW-1:289])==2;
     assign ad[s]=link_rx_d[LANE];assign pm[s]=link_rx_d[LANE][23:0];
     assign link_rx_r[LANE]=(kind(link_rx_d[LANE][FW-1:289])==0)?raw_data_r:1'b1;
     wire [1:0] mr;wire [FW-1:0] md[0:1];
     assign md[0]=xod[s];assign md[1]=cd[s];
     stream_arbiter txm(.clk(clk),.rst(rst),.s_valid({cv[s],xov[s]}),.s_ready(mr),.s_frame(md),
       .m_valid(link_tx_v[LANE]),.m_ready(link_tx_r[LANE]),.m_frame(link_tx_d[LANE]),.source());
     assign xready[s]=mr[0];assign cr[s]=mr[1];
   end
   x_die #(.XID(x),.CELLS(X_CELLS),.TX_CELLS(TX_CELLS),.CONTROL_RESERVE(CONTROL_RESERVE),
     .REORDER_CELLS(REORDER_CELLS),.XS_CREDIT(XS_CREDIT),.WINDOW(WINDOW),.ACK_MODE(0),
     .ACK_THRESHOLD(ACK_THRESHOLD),.ACK_TIMEOUT(ACK_TIMEOUT),
     .ACK_RETRY_TIMEOUT(ACK_RETRY_TIMEOUT),.ACK_USES_CREDIT(0),
     // Each GTP may borrow the full 10G port rate when its sibling is idle;
     // the independent port token bucket still caps their combined rate at
     // 10 Gb/s.  The former value 30 imposed a non-work-conserving 6G ceiling
     // on the single-active-GTP traffic used by the four-port hardware test.
     // Give the core scheduler 1.28x speedup.  The downstream finite FIFO and
     // real 10G serial link remain the wire-rate authority.
     .PORT_QBYTES(ESC_PORT_QBYTES),.GTP_QBYTES(ESC_PORT_QBYTES)) die(
     .clk(clk),.rst(rst),.shaping(1'b1),.initial_seq(initial_seq),.weight0(4'd1),.weight1(4'd3),
     .iv(rxv),.ir(rxr),.id(rxd),.ov(xov),.ready(xready),.od(xod),.ctrlv(cv),.ctrlr(cr),.ctrld(cd),
     .ackv(av),.ackd(ad),.pfcv(pv),.pfcm(pm),.paused(pause_state[x]),.initialized(ini[x]),.empty(emp[x]),
     .fault(flt[x]),.fault_detail(detail[x]),.occupancy(occupancy[x]),.highwater(highwater[x]),
     .tx_used(tx_used[x]),.credit_sum(credit_balance[x]),
     .return_pending(ack_return_pending[x]),.return_sent(ack_return_sent[x]),
     .credit_stalls(credit_stalls[x]),.consumed(credit_consumed[x]),.restored(credit_restored[x]),
     .voq_used(voq_used[x]),.voq_highwater(voq_highwater[x]),
     .credit_rtt_last(credit_rtt_last[x]),.credit_rtt_max(credit_rtt_max[x]),
     .credit_rtt_samples(credit_rtt_samples[x]),
     .esc_idle_no_head(esc_idle_no_head[x]),.esc_idle_credit(esc_idle_credit[x]),
     .esc_idle_pause(esc_idle_pause[x]),.esc_idle_tx_space(esc_idle_tx_space[x]),
     .esc_idle_policy(esc_idle_policy[x]),.esc_prefetch_full(esc_prefetch_full[x]),
     .pool_read_gap_cycles(pool_read_gap_cycles[x]));
 end endgenerate
endmodule

