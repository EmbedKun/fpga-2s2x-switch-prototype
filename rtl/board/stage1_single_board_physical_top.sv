`timescale 1ns/1ps

// Single-VU29P physical-link Stage-1 prototype.
//
// Quad124: four ALPS-facing 10GBASE-R lanes.
// Quad126: S-side endpoints of the four S<->X links.
// Quad224: X-side endpoints of the four S<->X links.
//
// Quad126 and Quad224 must be connected by a four-lane, full-duplex optical
// cable.  The two partitions share only the board clock/reset and diagnostics;
// all packets, credit ACKs and pause messages traverse the physical PCS/GT
// path.  The S partition keeps the verified forwarding datapath; the X
// partition uses a one-command look-ahead pipeline so selection of the next
// packet overlaps transmission of the current packet.
module stage1_single_board_physical_top(
 input  wire       clk_in_p,clk_in_n,
 input  wire       ext_refclk_p,ext_refclk_n,
 input  wire [3:0] ext_rxp,ext_rxn,
 output wire [3:0] ext_txp,ext_txn,
 input  wire       s_fab_refclk_p,s_fab_refclk_n,
 input  wire [3:0] s_fab_rxp,s_fab_rxn,
 output wire [3:0] s_fab_txp,s_fab_txn,
 input  wire       x_fab_refclk_p,x_fab_refclk_n,
 input  wire [3:0] x_fab_rxp,x_fab_rxn,
 output wire [3:0] x_fab_txp,x_fab_txn
);
  import fabric_pkg::*;

  wire clk200,core_clk;
  wire dclk=core_clk;
  IBUFDS #(.DIFF_TERM("TRUE"),.IBUF_LOW_PWR("FALSE"),.IOSTANDARD("LVDS")) sysib(
    .I(clk_in_p),.IB(clk_in_n),.O(clk200));
  BUFGCE_DIV #(.BUFGCE_DIVIDE(2),.SIM_DEVICE("ULTRASCALE_PLUS")) cdiv(
    .I(clk200),.CE(1'b1),.CLR(1'b0),.O(core_clk));

  reg [15:0] rc=0;
  always @(posedge dclk) if(!(&rc)) rc<=rc+1'b1;
  wire reset=~(&rc);
  reg [26:0] pc=0;
  always @(posedge dclk) if(reset||pc==99_999_999) pc<=0;else pc<=pc+1'b1;
  wire pm_tick=pc==99_999_999;

  // ALPS-facing Quad124.
  wire [3:0] etxc,erxc,eurt,eurr,egood,elock,estatus,ehiber,edone;
  wire [31:0] erxd[0:3],etxd[0:3];
  wire [3:0] erxctl[0:3],etxctl[0:3];
  pcs_ext_quad124_shell u_pcs_ext_quad124(
    .dclk(dclk),.sys_reset(reset),.pm_tick(pm_tick),
    .gt_refclk_p(ext_refclk_p),.gt_refclk_n(ext_refclk_n),
    .gt_rxp_in(ext_rxp),.gt_rxn_in(ext_rxn),.gt_txp_out(ext_txp),.gt_txn_out(ext_txn),
    .tx_clk(etxc),.rx_clk(erxc),.user_tx_reset(eurt),.user_rx_reset(eurr),
    .rx_d(erxd),.tx_d(etxd),.rx_c(erxctl),.tx_c(etxctl),
    .gt_powergood(egood),.rx_block_lock(elock),.rx_status(estatus),
    .rx_hi_ber(ehiber),.gpcs_resetdone(edone));

  // S-side fabric endpoint on Quad126.
  wire [3:0] stxc,srxc,surt,surr,sgood,slock,sstatus,shiber,sdone;
`ifdef INTERNAL_25G_SPEEDUP
  wire [63:0] srx_axis_d[0:3],stx_axis_d[0:3];
  wire [7:0] srx_axis_k[0:3],stx_axis_k[0:3];
  wire [3:0] srx_axis_v,srx_axis_l,srx_axis_u;
  wire [3:0] stx_axis_v,stx_axis_l,stx_axis_u,stx_axis_r;
  mac25g_fabric_s_quad126_shell u_pcs_s_quad126(
    .dclk(dclk),.sys_reset(reset),.pm_tick(pm_tick),
    .gt_refclk_p(s_fab_refclk_p),.gt_refclk_n(s_fab_refclk_n),
    .gt_rxp_in(s_fab_rxp),.gt_rxn_in(s_fab_rxn),
    .gt_txp_out(s_fab_txp),.gt_txn_out(s_fab_txn),
    .tx_clk(stxc),.rx_clk(srxc),.user_tx_reset(surt),.user_rx_reset(surr),
    .rx_tdata(srx_axis_d),.rx_tkeep(srx_axis_k),.rx_tvalid(srx_axis_v),
    .rx_tlast(srx_axis_l),.rx_tuser(srx_axis_u),
    .tx_tdata(stx_axis_d),.tx_tkeep(stx_axis_k),.tx_tvalid(stx_axis_v),
    .tx_tlast(stx_axis_l),.tx_tuser(stx_axis_u),.tx_tready(stx_axis_r),
    .gt_powergood(sgood),.rx_block_lock(slock),.rx_status(sstatus),
    .rx_hi_ber(shiber),.gpcs_resetdone(sdone));
`else
  wire [31:0] srxd[0:3],stxd[0:3];
  wire [3:0] srxctl[0:3],stxctl[0:3];
  pcs_fabric_s_quad126_shell u_pcs_s_quad126(
    .dclk(dclk),.sys_reset(reset),.pm_tick(pm_tick),
    .gt_refclk_p(s_fab_refclk_p),.gt_refclk_n(s_fab_refclk_n),
    .gt_rxp_in(s_fab_rxp),.gt_rxn_in(s_fab_rxn),
    .gt_txp_out(s_fab_txp),.gt_txn_out(s_fab_txn),
    .tx_clk(stxc),.rx_clk(srxc),.user_tx_reset(surt),.user_rx_reset(surr),
    .rx_d(srxd),.tx_d(stxd),.rx_c(srxctl),.tx_c(stxctl),
    .gt_powergood(sgood),.rx_block_lock(slock),.rx_status(sstatus),
    .rx_hi_ber(shiber),.gpcs_resetdone(sdone));
`endif

  // X-side fabric endpoint on Quad224.  This is a separate PCS/GT instance;
  // the RTL contains no internal connection to the Quad126 endpoint.
  wire [3:0] xtxc,xrxc,xurt,xurr,xgood,xlock,xstatus,xhiber,xdone;
`ifdef INTERNAL_25G_SPEEDUP
  wire [63:0] xrx_axis_d[0:3],xtx_axis_d[0:3];
  wire [7:0] xrx_axis_k[0:3],xtx_axis_k[0:3];
  wire [3:0] xrx_axis_v,xrx_axis_l,xrx_axis_u;
  wire [3:0] xtx_axis_v,xtx_axis_l,xtx_axis_u,xtx_axis_r;
  mac25g_fabric_x_quad224_shell u_pcs_x_quad224(
    .dclk(dclk),.sys_reset(reset),.pm_tick(pm_tick),
    .gt_refclk_p(x_fab_refclk_p),.gt_refclk_n(x_fab_refclk_n),
    .gt_rxp_in(x_fab_rxp),.gt_rxn_in(x_fab_rxn),
    .gt_txp_out(x_fab_txp),.gt_txn_out(x_fab_txn),
    .tx_clk(xtxc),.rx_clk(xrxc),.user_tx_reset(xurt),.user_rx_reset(xurr),
    .rx_tdata(xrx_axis_d),.rx_tkeep(xrx_axis_k),.rx_tvalid(xrx_axis_v),
    .rx_tlast(xrx_axis_l),.rx_tuser(xrx_axis_u),
    .tx_tdata(xtx_axis_d),.tx_tkeep(xtx_axis_k),.tx_tvalid(xtx_axis_v),
    .tx_tlast(xtx_axis_l),.tx_tuser(xtx_axis_u),.tx_tready(xtx_axis_r),
    .gt_powergood(xgood),.rx_block_lock(xlock),.rx_status(xstatus),
    .rx_hi_ber(xhiber),.gpcs_resetdone(xdone));
`else
  wire [31:0] xrxd[0:3],xtxd[0:3];
  wire [3:0] xrxctl[0:3],xtxctl[0:3];
  pcs_fabric_x_quad224_shell u_pcs_x_quad224(
    .dclk(dclk),.sys_reset(reset),.pm_tick(pm_tick),
    .gt_refclk_p(x_fab_refclk_p),.gt_refclk_n(x_fab_refclk_n),
    .gt_rxp_in(x_fab_rxp),.gt_rxn_in(x_fab_rxn),
    .gt_txp_out(x_fab_txp),.gt_txn_out(x_fab_txn),
    .tx_clk(xtxc),.rx_clk(xrxc),.user_tx_reset(xurt),.user_rx_reset(xurr),
    .rx_d(xrxd),.tx_d(xtxd),.rx_c(xrxctl),.tx_c(xtxctl),
    .gt_powergood(xgood),.rx_block_lock(xlock),.rx_status(xstatus),
    .rx_hi_ber(xhiber),.gpcs_resetdone(xdone));
`endif

  // Credits are counted in 160-byte CBFC units while packet stores use
  // 64-byte cells.  A 1536-unit S->X window reserves 3840 store cells per
  // upstream S, so the two S inputs reserve at most 7680 of each X's 16384
  // shared cells.  The reverse X->S window is also 1536 units/path: two paths
  // reserve at most 2*1536*160/64 = 7680 of each S's 8192 reorder cells,
  // Credit is bounded by the physical RX admission boundary, not merely by
  // the downstream shared pool.  An 8192-group RX FIFO admits up to 7168
  // 16-byte groups (112 KiB) while reserving a complete maximum frame.  A
  // 640-cell CBFC window is 100 KiB, leaving 12 KiB for in-band ACK/PFC and
  // CDC visibility.  The former 1536-cell window (240 KiB) could legally
  // overrun the boundary; the earlier 256-cell window was safe but produced
  // credit bubbles at four-port line rate.
  wire [3:0] iv,ir,ov,ordy;
  wire [FW-1:0] id[0:3],od[0:3];
  wire [3:0] s_link_tx_v,s_link_tx_r,s_link_rx_v,s_link_rx_r;
  wire [FW-1:0] s_link_tx_d[0:3],s_link_rx_d[0:3];
  wire sini,sempty,sfault;
  wire [31:0] s_credit_balance[0:1][0:1],s_credit_stalls[0:1][0:1];
  wire [31:0] s_credit_consumed[0:1][0:1],s_credit_restored[0:1][0:1];
  wire [31:0] s_credit_rtt_last[0:1][0:1],s_credit_rtt_max[0:1][0:1],s_credit_rtt_samples[0:1][0:1];
  wire [31:0] s_qmu_used[0:1][0:1],s_qmu_highwater[0:1][0:1];
  wire [31:0] s_ack_pending[0:1][0:1],s_ack_sent[0:1][0:1],s_ack_received[0:1][0:1];
  wire [31:0] s_reorder_highwater[0:1],s_oq_highwater[0:1];
  wire [31:0] s_reorder_hole_cycles[0:1],s_reorder_hole_events[0:1],s_reorder_hole_max_age[0:1];
  wire [31:0] s_pause_events[0:1],s_resume_events[0:1];
  wire [3:0] s_pause_state[0:1];
  (* keep_hierarchy="yes" *) ws22_s_partition #(.QMU_CELLS(768),
    .REORDER_CELLS(8192),.OQ_CELLS(2048),.TX_CELLS(256),.LINK_TX_CELLS(512),
    .RX_STAGE_CELLS(64),
    .X_CREDIT(640),.ACK_THRESHOLD(128),.ACK_TIMEOUT(2048),.ACK_RETRY_TIMEOUT(65536),
    .PFC_REFRESH(65536)) u_s_partition(
    .clk(core_clk),.rst(reset),.initial_seq(16'd0),.spray_mode(3'd4),
    .line_cos_paused(8'd0),.iv(iv),.ir(ir),.id(id),.ov(ov),.ready(ordy),.od(od),
    .link_tx_v(s_link_tx_v),.link_tx_r(s_link_tx_r),.link_tx_d(s_link_tx_d),
    .link_rx_v(s_link_rx_v),.link_rx_r(s_link_rx_r),.link_rx_d(s_link_rx_d),
    .initialized(sini),.empty(sempty),.fault(sfault),
    .credit_balance(s_credit_balance),.credit_stalls(s_credit_stalls),
    .credit_consumed(s_credit_consumed),.credit_restored(s_credit_restored),
    .credit_rtt_last(s_credit_rtt_last),.credit_rtt_max(s_credit_rtt_max),
    .credit_rtt_samples(s_credit_rtt_samples),
    .qmu_used(s_qmu_used),.qmu_highwater(s_qmu_highwater),
    .ack_return_pending(s_ack_pending),.ack_return_sent(s_ack_sent),
    .ack_received(s_ack_received),.reorder_highwater(s_reorder_highwater),
    .reorder_hole_cycles(s_reorder_hole_cycles),.reorder_hole_events(s_reorder_hole_events),
    .reorder_hole_max_age(s_reorder_hole_max_age),
    .oq_highwater(s_oq_highwater),.pause_events(s_pause_events),
    .resume_events(s_resume_events),.pause_state(s_pause_state));

  // The X partition is also instantiated without changing its parameters or
  // internal implementation.
  wire [3:0] x_link_tx_v,x_link_tx_r,x_link_rx_v,x_link_rx_r;
  wire [FW-1:0] x_link_tx_d[0:3],x_link_rx_d[0:3];
  wire xini,xempty,xfault;
  wire [31:0] x_occ[0:1],x_highwater[0:1];
  wire [31:0] x_voq_used[0:1][0:15],x_voq_highwater[0:1][0:15];
  wire [31:0] x_tx_used[0:1][0:1],x_credit_balance[0:1][0:1];
  wire [31:0] x_ack_pending[0:1][0:1],x_ack_sent[0:1][0:1],x_ack_received[0:1][0:1];
  wire [31:0] x_credit_stalls[0:1];
  wire [31:0] x_credit_consumed[0:1][0:1],x_credit_restored[0:1][0:1];
  wire [31:0] x_credit_rtt_last[0:1][0:1],x_credit_rtt_max[0:1][0:1],x_credit_rtt_samples[0:1][0:1];
  wire [31:0] x_esc_idle_no_head[0:1],x_esc_idle_credit[0:1],x_esc_idle_pause[0:1];
  wire [31:0] x_esc_idle_tx_space[0:1],x_esc_idle_policy[0:1],x_esc_prefetch_full[0:1];
  wire [31:0] x_pool_read_gap_cycles[0:1];
  wire [7:0] x_pause_state[0:1];
  // Keep both physical directions symmetric so neither credit loop limits the
  // balanced four-port experiment.
  (* keep_hierarchy="yes" *) ws22_x_partition #(.XS_CREDIT(640),.RX_STAGE_CELLS(64),
    .ACK_THRESHOLD(128),.ACK_TIMEOUT(2048),.ACK_RETRY_TIMEOUT(65536)) u_x_partition(
    .clk(core_clk),.rst(reset),.initial_seq(16'd0),
    .link_tx_v(x_link_tx_v),.link_tx_r(x_link_tx_r),.link_tx_d(x_link_tx_d),
    .link_rx_v(x_link_rx_v),.link_rx_r(x_link_rx_r),.link_rx_d(x_link_rx_d),
    .initialized(xini),.empty(xempty),.fault(xfault),
    .occupancy(x_occ),.highwater(x_highwater),.voq_used(x_voq_used),
    .voq_highwater(x_voq_highwater),.tx_used(x_tx_used),
    .credit_balance(x_credit_balance),.ack_return_pending(x_ack_pending),
    .ack_return_sent(x_ack_sent),.ack_received(x_ack_received),
    .credit_stalls(x_credit_stalls),.credit_consumed(x_credit_consumed),
    .credit_restored(x_credit_restored),.credit_rtt_last(x_credit_rtt_last),
    .credit_rtt_max(x_credit_rtt_max),.credit_rtt_samples(x_credit_rtt_samples),
    .esc_idle_no_head(x_esc_idle_no_head),.esc_idle_credit(x_esc_idle_credit),
    .esc_idle_pause(x_esc_idle_pause),.esc_idle_tx_space(x_esc_idle_tx_space),
    .esc_idle_policy(x_esc_idle_policy),.esc_prefetch_full(x_esc_prefetch_full),
    .pool_read_gap_cycles(x_pool_read_gap_cycles),.pause_state(x_pause_state));

  wire [31:0] ext_rx_accepted[0:3],ext_rx_dropped_raw[0:3],ext_rx_highwater_raw[0:3];
  wire [31:0] ext_rx_dropped[0:3],ext_rx_highwater[0:3];
  wire [31:0] ext_tx_transmitted_raw[0:3],ext_tx_transmitted[0:3];
  genvar p;
  generate for(p=0;p<4;p=p+1) begin:G_EXT_LINK
    wire rxov,rxpe,txuf;
    wire [2:0] rxd_detail;
    (* keep_hierarchy="yes" *) xgmii32_to_fabric_async #(
      // 8192 x 16-byte groups = 128 KiB, matching the Stage-1 external RX
      // CDC requirement.  Reserve 8 KiB (512 groups) so a complete maximum
      // 4-KiB frame plus CDC/admission margin may arrive after prog_full is
      // observed.  The former 32-KiB prototype FIFO repeatedly reached its
      // 24-KiB admission point under ALPS replay even though the downstream
      // links and credit loops remained lossless.
      .SOURCE_PORT(p),.FIFO_DEPTH(8192),.MAX_FRAME_CHUNKS(512),.PRESERVE_FCS(1)
    ) u_ext_rx(
      .rx_clk(erxc[p]),.core_clk(core_clk),.reset(reset),
      .rx_d(erxd[p]),.rx_c(erxctl[p]),.m_valid(iv[p]),.m_ready(ir[p]),.m_frame(id[p]),
      .overflow_sticky(rxov),.protocol_error_sticky(rxpe),
      .protocol_detail_sticky(rxd_detail),.accepted_frames(ext_rx_accepted[p]),
      .dropped_frames(ext_rx_dropped_raw[p]),.fifo_highwater_groups(ext_rx_highwater_raw[p]));
    // 512 x 16-byte groups = 8 KiB, matching the Stage-1 per-egress TX
    // elasticity budget.  The complete-frame guard prevents a frame from
    // starting before all of its groups have crossed the CDC boundary.
    (* keep_hierarchy="yes" *) fabric_to_xgmii32_async #(.FIFO_DEPTH(512),.GENERATE_FCS(0)) u_ext_tx(
      .core_clk(core_clk),.tx_clk(etxc[p]),.reset(reset),
      .s_frame(od[p]),.s_valid(ov[p]),.s_ready(ordy[p]),
      .tx_d(etxd[p]),.tx_c(etxctl[p]),.underflow_sticky(txuf),
      .transmitted_frames(ext_tx_transmitted_raw[p]));
    // accepted_frames is already generated in core_clk.  Drop/high-water
    // counters live in the lane RX clock and cross as Gray-coded diagnostics.
    xpm_cdc_gray #(.DEST_SYNC_FF(2),.INIT_SYNC_FF(1),.REG_OUTPUT(1),
      .SIM_ASSERT_CHK(0),.SIM_LOSSLESS_GRAY_CHK(0),.WIDTH(32)) ext_drop_cdc(
      .src_clk(erxc[p]),.src_in_bin(ext_rx_dropped_raw[p]),
      .dest_clk(core_clk),.dest_out_bin(ext_rx_dropped[p]));
    xpm_cdc_gray #(.DEST_SYNC_FF(2),.INIT_SYNC_FF(1),.REG_OUTPUT(1),
      .SIM_ASSERT_CHK(0),.SIM_LOSSLESS_GRAY_CHK(0),.WIDTH(32)) ext_highwater_cdc(
      .src_clk(erxc[p]),.src_in_bin(ext_rx_highwater_raw[p]),
      .dest_clk(core_clk),.dest_out_bin(ext_rx_highwater[p]));
    xpm_cdc_gray #(.DEST_SYNC_FF(2),.INIT_SYNC_FF(1),.REG_OUTPUT(1),
      .SIM_ASSERT_CHK(0),.SIM_LOSSLESS_GRAY_CHK(0),.WIDTH(32)) ext_tx_count_cdc(
      .src_clk(etxc[p]),.src_in_bin(ext_tx_transmitted_raw[p]),
      .dest_clk(core_clk),.dest_out_bin(ext_tx_transmitted[p]));
  end endgenerate

  // S endpoint: fabric frames are serialized onto Quad126.
  wire [3:0] s_fab_rx_bad_header,s_fab_rx_overflow,s_fab_tx_underflow;
  wire [31:0] s_fab_rx_accepted[0:3],s_fab_rx_dropped[0:3];
  wire [31:0] s_fab_rx_highwater[0:3],s_fab_tx_transmitted[0:3];
  generate for(p=0;p<4;p=p+1) begin:G_S_FABRIC_LINK
`ifdef INTERNAL_25G_SPEEDUP
    (* keep_hierarchy="yes" *) fabric_axis64_link #(.RX_FIFO_DEPTH(1024),
      .RX_MAX_FRAME_CHUNKS(256),.TX_FIFO_DEPTH(512)) u_link(
      .core_clk(core_clk),.reset(reset),.rx_clk(srxc[p]),.tx_clk(stxc[p]),
      .rx_tdata(srx_axis_d[p]),.rx_tkeep(srx_axis_k[p]),
      .rx_tvalid(srx_axis_v[p]),.rx_tlast(srx_axis_l[p]),.rx_tuser(srx_axis_u[p]),
      .tx_tdata(stx_axis_d[p]),.tx_tkeep(stx_axis_k[p]),
      .tx_tvalid(stx_axis_v[p]),.tx_tlast(stx_axis_l[p]),.tx_tuser(stx_axis_u[p]),
      .tx_tready(stx_axis_r[p]),
      .core_tx_d(s_link_tx_d[p]),.core_tx_v(s_link_tx_v[p]),.core_tx_r(s_link_tx_r[p]),
      .core_rx_d(s_link_rx_d[p]),.core_rx_v(s_link_rx_v[p]),.core_rx_r(s_link_rx_r[p]),
      .rx_bad_header(s_fab_rx_bad_header[p]),.rx_overflow(s_fab_rx_overflow[p]),
      .rx_accepted_frames(s_fab_rx_accepted[p]),.rx_dropped_frames(s_fab_rx_dropped[p]),
      .tx_transmitted_frames(s_fab_tx_transmitted[p]));
    assign s_fab_tx_underflow[p]=1'b0;
    assign s_fab_rx_highwater[p]=32'd0;
`else
    (* keep_hierarchy="yes" *) fabric_xgmii_link #(.RX_FIFO_DEPTH(8192),
      .RX_MAX_FRAME_CHUNKS(1024),.TX_FIFO_DEPTH(512),
      // Compact private-link metadata removes the former 32-byte envelope.
      // ACK/PFC frames are padded to a standards-safe 64 wire bytes by the
      // serializer and restored to one 32-byte logical beat by the receiver.
      // This is a private point-to-point fabric link, not a peer-facing
      // Ethernet MAC.  Four idle bytes retain an unambiguous packet boundary
      // and provide the headroom required for in-band cumulative ACKs.
      .COMPACT_TRANSPORT(1),.IFG_WORDS(1)) u_link(
      .core_clk(core_clk),.reset(reset),.rx_clk(srxc[p]),.tx_clk(stxc[p]),
      .rx_d(srxd[p]),.rx_c(srxctl[p]),.tx_d(stxd[p]),.tx_c(stxctl[p]),
      .core_tx_d(s_link_tx_d[p]),.core_tx_v(s_link_tx_v[p]),.core_tx_r(s_link_tx_r[p]),
      .core_rx_d(s_link_rx_d[p]),.core_rx_v(s_link_rx_v[p]),.core_rx_r(s_link_rx_r[p]),
      .rx_bad_header(s_fab_rx_bad_header[p]),.rx_overflow(s_fab_rx_overflow[p]),
      .tx_underflow(s_fab_tx_underflow[p]),.rx_accepted_frames(s_fab_rx_accepted[p]),
      .rx_dropped_frames(s_fab_rx_dropped[p]),.rx_fifo_highwater_groups(s_fab_rx_highwater[p]),
      .tx_transmitted_frames(s_fab_tx_transmitted[p]));
`endif
  end endgenerate

  // X endpoint: the only source of x_link_rx_* is Quad224 RX, and the only
  // destination of x_link_tx_* is Quad224 TX.  This enforces the optical path.
  wire [3:0] x_fab_rx_bad_header,x_fab_rx_overflow,x_fab_tx_underflow;
  wire [31:0] x_fab_rx_accepted[0:3],x_fab_rx_dropped[0:3];
  wire [31:0] x_fab_rx_highwater[0:3],x_fab_tx_transmitted[0:3];
  generate for(p=0;p<4;p=p+1) begin:G_X_FABRIC_LINK
`ifdef INTERNAL_25G_SPEEDUP
    (* keep_hierarchy="yes" *) fabric_axis64_link #(.RX_FIFO_DEPTH(1024),
      .RX_MAX_FRAME_CHUNKS(256),.TX_FIFO_DEPTH(512)) u_link(
      .core_clk(core_clk),.reset(reset),.rx_clk(xrxc[p]),.tx_clk(xtxc[p]),
      .rx_tdata(xrx_axis_d[p]),.rx_tkeep(xrx_axis_k[p]),
      .rx_tvalid(xrx_axis_v[p]),.rx_tlast(xrx_axis_l[p]),.rx_tuser(xrx_axis_u[p]),
      .tx_tdata(xtx_axis_d[p]),.tx_tkeep(xtx_axis_k[p]),
      .tx_tvalid(xtx_axis_v[p]),.tx_tlast(xtx_axis_l[p]),.tx_tuser(xtx_axis_u[p]),
      .tx_tready(xtx_axis_r[p]),
      .core_tx_d(x_link_tx_d[p]),.core_tx_v(x_link_tx_v[p]),.core_tx_r(x_link_tx_r[p]),
      .core_rx_d(x_link_rx_d[p]),.core_rx_v(x_link_rx_v[p]),.core_rx_r(x_link_rx_r[p]),
      .rx_bad_header(x_fab_rx_bad_header[p]),.rx_overflow(x_fab_rx_overflow[p]),
      .rx_accepted_frames(x_fab_rx_accepted[p]),.rx_dropped_frames(x_fab_rx_dropped[p]),
      .tx_transmitted_frames(x_fab_tx_transmitted[p]));
    assign x_fab_tx_underflow[p]=1'b0;
    assign x_fab_rx_highwater[p]=32'd0;
`else
    (* keep_hierarchy="yes" *) fabric_xgmii_link #(.RX_FIFO_DEPTH(8192),
      .RX_MAX_FRAME_CHUNKS(1024),.TX_FIFO_DEPTH(512),
      .COMPACT_TRANSPORT(1),.IFG_WORDS(1)) u_link(
      .core_clk(core_clk),.reset(reset),.rx_clk(xrxc[p]),.tx_clk(xtxc[p]),
      .rx_d(xrxd[p]),.rx_c(xrxctl[p]),.tx_d(xtxd[p]),.tx_c(xtxctl[p]),
      .core_tx_d(x_link_tx_d[p]),.core_tx_v(x_link_tx_v[p]),.core_tx_r(x_link_tx_r[p]),
      .core_rx_d(x_link_rx_d[p]),.core_rx_v(x_link_rx_v[p]),.core_rx_r(x_link_rx_r[p]),
      .rx_bad_header(x_fab_rx_bad_header[p]),.rx_overflow(x_fab_rx_overflow[p]),
      .tx_underflow(x_fab_tx_underflow[p]),.rx_accepted_frames(x_fab_rx_accepted[p]),
      .rx_dropped_frames(x_fab_rx_dropped[p]),.rx_fifo_highwater_groups(x_fab_rx_highwater[p]),
      .tx_transmitted_frames(x_fab_tx_transmitted[p]));
`endif
  end endgenerate

  // End-to-end conservation scan.  The six banks cover every packet boundary
  // in wire order without adding a very wide ILA probe:
  //   external RX -> S fabric TX -> X fabric RX -> X fabric TX
  //               -> S fabric RX -> external TX.
  // Each bank contains two groups of four lanes.  A before/after snapshot can
  // therefore locate the first boundary whose delta is not conserved and can
  // distinguish a receiver's deliberate whole-frame rejection from a line
  // error or a scheduler stall.
  reg [5:0] diag_path_scan_index=0,diag_path_scan_stage_tag=0,diag_path_scan_tag=0;
  reg [31:0] diag_path_scan_stage_data[0:5];
  reg [31:0] diag_path_scan_data=0;
  always @(posedge core_clk) begin
    if(reset) begin
      diag_path_scan_index<=0;diag_path_scan_stage_tag<=0;diag_path_scan_tag<=0;
      diag_path_scan_data<=0;
      diag_path_scan_stage_data[0]<=0;diag_path_scan_stage_data[1]<=0;
      diag_path_scan_stage_data[2]<=0;diag_path_scan_stage_data[3]<=0;
      diag_path_scan_stage_data[4]<=0;diag_path_scan_stage_data[5]<=0;
    end else begin
      diag_path_scan_stage_tag<=diag_path_scan_index;
      if(diag_path_scan_index==6'd47) diag_path_scan_index<=0;
      else diag_path_scan_index<=diag_path_scan_index+1'b1;

      diag_path_scan_stage_data[0]<=diag_path_scan_index[2] ?
        ext_rx_dropped[diag_path_scan_index[1:0]] :
        ext_rx_accepted[diag_path_scan_index[1:0]];
      diag_path_scan_stage_data[1]<=diag_path_scan_index[2] ?
        ext_tx_transmitted[diag_path_scan_index[1:0]] :
        ext_rx_highwater[diag_path_scan_index[1:0]];
      diag_path_scan_stage_data[2]<=diag_path_scan_index[2] ?
        x_fab_rx_accepted[diag_path_scan_index[1:0]] :
        s_fab_tx_transmitted[diag_path_scan_index[1:0]];
      diag_path_scan_stage_data[3]<=diag_path_scan_index[2] ?
        x_fab_rx_highwater[diag_path_scan_index[1:0]] :
        x_fab_rx_dropped[diag_path_scan_index[1:0]];
      diag_path_scan_stage_data[4]<=diag_path_scan_index[2] ?
        s_fab_rx_accepted[diag_path_scan_index[1:0]] :
        x_fab_tx_transmitted[diag_path_scan_index[1:0]];
      diag_path_scan_stage_data[5]<=diag_path_scan_index[2] ?
        s_fab_rx_highwater[diag_path_scan_index[1:0]] :
        s_fab_rx_dropped[diag_path_scan_index[1:0]];

      diag_path_scan_tag<=diag_path_scan_stage_tag;
      case(diag_path_scan_stage_tag[5:3])
        0:diag_path_scan_data<=diag_path_scan_stage_data[0];
        1:diag_path_scan_data<=diag_path_scan_stage_data[1];
        2:diag_path_scan_data<=diag_path_scan_stage_data[2];
        3:diag_path_scan_data<=diag_path_scan_stage_data[3];
        4:diag_path_scan_data<=diag_path_scan_stage_data[4];
        5:diag_path_scan_data<=diag_path_scan_stage_data[5];
        default:diag_path_scan_data<=0;
      endcase
    end
  end

  // Synchronize link status for a compact ILA/status probe.  These registers
  // are diagnostic-only and never feed packet control.
  (* ASYNC_REG="TRUE" *) reg [35:0] diag_link_meta=0,diag_link_sync=0;
  // Sticky PCS/adapter fault indications are generated in twelve independent
  // RX/TX user-clock domains.  They are diagnostic levels, never datapath
  // controls, so sample them through a conventional two-flop core-clock CDC
  // before feeding the ILA.  Connecting the raw levels directly to the ILA
  // incorrectly creates sub-cycle GT-clock -> core_clk timing requirements.
  wire [23:0] diag_fabric_fault_async={
    x_fab_tx_underflow,x_fab_rx_overflow,x_fab_rx_bad_header,
    s_fab_tx_underflow,s_fab_rx_overflow,s_fab_rx_bad_header};
  (* ASYNC_REG="TRUE" *) reg [23:0] diag_fabric_fault_meta=0,diag_fabric_fault_sync=0;
  always @(posedge core_clk) begin
    diag_link_meta<={xhiber,xlock,xgood,shiber,slock,sgood,ehiber,elock,egood};
    diag_link_sync<=diag_link_meta;
    diag_fabric_fault_meta<=diag_fabric_fault_async;
    diag_fabric_fault_sync<=diag_fabric_fault_meta;
  end

  // Preserve the compact counter scans used by the two-board images.  They
  // provide all flow-control and buffer high-water evidence without a very
  // wide device-spanning ILA fanout.
  reg [5:0] diag_s_scan_index[0:1],diag_s_scan_stage_tag[0:1],diag_s_scan_tag[0:1];
  reg [31:0] diag_s_scan_stage_data[0:1][0:4],diag_s_scan_data[0:1];
  genvar ds;
  generate for(ds=0;ds<2;ds=ds+1) begin:G_DIAG_SCAN_S
    always @(posedge core_clk) begin
      if(reset) begin
        diag_s_scan_index[ds]<=0;diag_s_scan_stage_tag[ds]<=0;diag_s_scan_tag[ds]<=0;
        diag_s_scan_data[ds]<=0;diag_s_scan_stage_data[ds][0]<=0;
        diag_s_scan_stage_data[ds][1]<=0;diag_s_scan_stage_data[ds][2]<=0;
        diag_s_scan_stage_data[ds][3]<=0;diag_s_scan_stage_data[ds][4]<=0;
      end else begin
        diag_s_scan_stage_tag[ds]<=diag_s_scan_index[ds];
        if(diag_s_scan_index[ds]==6'd39) diag_s_scan_index[ds]<=0;
        else diag_s_scan_index[ds]<=diag_s_scan_index[ds]+1'b1;
        case(diag_s_scan_index[ds][2:0])
          0:begin diag_s_scan_stage_data[ds][0]<=s_credit_balance[ds][0];diag_s_scan_stage_data[ds][1]<=s_ack_pending[ds][0];diag_s_scan_stage_data[ds][2]<=s_reorder_highwater[ds];end
          1:begin diag_s_scan_stage_data[ds][0]<=s_credit_balance[ds][1];diag_s_scan_stage_data[ds][1]<=s_ack_pending[ds][1];diag_s_scan_stage_data[ds][2]<=s_oq_highwater[ds];end
          2:begin diag_s_scan_stage_data[ds][0]<=s_credit_stalls[ds][0];diag_s_scan_stage_data[ds][1]<=s_ack_sent[ds][0];diag_s_scan_stage_data[ds][2]<=s_pause_events[ds];end
          3:begin diag_s_scan_stage_data[ds][0]<=s_credit_stalls[ds][1];diag_s_scan_stage_data[ds][1]<=s_ack_sent[ds][1];diag_s_scan_stage_data[ds][2]<=s_resume_events[ds];end
          4:begin diag_s_scan_stage_data[ds][0]<=s_credit_consumed[ds][0];diag_s_scan_stage_data[ds][1]<=s_ack_received[ds][0];diag_s_scan_stage_data[ds][2]<={28'd0,s_pause_state[ds]};end
          5:begin diag_s_scan_stage_data[ds][0]<=s_credit_consumed[ds][1];diag_s_scan_stage_data[ds][1]<=s_ack_received[ds][1];diag_s_scan_stage_data[ds][2]<=s_reorder_hole_cycles[ds];end
          6:begin diag_s_scan_stage_data[ds][0]<=s_credit_restored[ds][0];diag_s_scan_stage_data[ds][1]<=s_qmu_highwater[ds][0];diag_s_scan_stage_data[ds][2]<=s_reorder_hole_events[ds];end
          7:begin diag_s_scan_stage_data[ds][0]<=s_credit_restored[ds][1];diag_s_scan_stage_data[ds][1]<=s_qmu_highwater[ds][1];diag_s_scan_stage_data[ds][2]<=s_reorder_hole_max_age[ds];end
        endcase
        case(diag_s_scan_index[ds][2:0])
          0:begin diag_s_scan_stage_data[ds][3]<=ext_rx_accepted[ds*2];diag_s_scan_stage_data[ds][4]<=s_credit_rtt_last[ds][0];end
          1:begin diag_s_scan_stage_data[ds][3]<=ext_rx_accepted[ds*2+1];diag_s_scan_stage_data[ds][4]<=s_credit_rtt_last[ds][1];end
          2:begin diag_s_scan_stage_data[ds][3]<=ext_rx_dropped[ds*2];diag_s_scan_stage_data[ds][4]<=s_credit_rtt_max[ds][0];end
          3:begin diag_s_scan_stage_data[ds][3]<=ext_rx_dropped[ds*2+1];diag_s_scan_stage_data[ds][4]<=s_credit_rtt_max[ds][1];end
          4:begin diag_s_scan_stage_data[ds][3]<=ext_rx_highwater[ds*2];diag_s_scan_stage_data[ds][4]<=s_credit_rtt_samples[ds][0];end
          5:begin diag_s_scan_stage_data[ds][3]<=ext_rx_highwater[ds*2+1];diag_s_scan_stage_data[ds][4]<=s_credit_rtt_samples[ds][1];end
          default:begin diag_s_scan_stage_data[ds][3]<=0;diag_s_scan_stage_data[ds][4]<=0;end
        endcase
        diag_s_scan_tag[ds]<=diag_s_scan_stage_tag[ds];
        case(diag_s_scan_stage_tag[ds][5:3])
          0:diag_s_scan_data[ds]<=diag_s_scan_stage_data[ds][0];
          1:diag_s_scan_data[ds]<=diag_s_scan_stage_data[ds][1];
          2:diag_s_scan_data[ds]<=diag_s_scan_stage_data[ds][2];
          3:diag_s_scan_data[ds]<=diag_s_scan_stage_data[ds][3];
          4:diag_s_scan_data[ds]<=diag_s_scan_stage_data[ds][4];
          default:diag_s_scan_data[ds]<=0;
        endcase
      end
    end
  end endgenerate

  reg [5:0] diag_x_scan_index[0:1],diag_x_scan_stage_tag[0:1],diag_x_scan_tag[0:1];
  reg [31:0] diag_x_scan_stage_data[0:1][0:6],diag_x_scan_data[0:1];
  genvar dx;
  generate for(dx=0;dx<2;dx=dx+1) begin:G_DIAG_SCAN_X
    always @(posedge core_clk) begin
      if(reset) begin
        diag_x_scan_index[dx]<=0;diag_x_scan_stage_tag[dx]<=0;diag_x_scan_tag[dx]<=0;
        diag_x_scan_data[dx]<=0;diag_x_scan_stage_data[dx][0]<=0;
        diag_x_scan_stage_data[dx][1]<=0;diag_x_scan_stage_data[dx][2]<=0;
        diag_x_scan_stage_data[dx][3]<=0;diag_x_scan_stage_data[dx][4]<=0;
        diag_x_scan_stage_data[dx][5]<=0;diag_x_scan_stage_data[dx][6]<=0;
      end else begin
        diag_x_scan_stage_tag[dx]<=diag_x_scan_index[dx];
        if(diag_x_scan_index[dx]==6'd55) diag_x_scan_index[dx]<=0;
        else diag_x_scan_index[dx]<=diag_x_scan_index[dx]+1'b1;
        case(diag_x_scan_index[dx][2:0])
          0:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][0];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][8];diag_x_scan_stage_data[dx][2]<=x_occ[dx];diag_x_scan_stage_data[dx][3]<=x_credit_consumed[dx][1];diag_x_scan_stage_data[dx][4]<=x_ack_received[dx][1];end
          1:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][1];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][9];diag_x_scan_stage_data[dx][2]<=x_highwater[dx];diag_x_scan_stage_data[dx][3]<=x_credit_restored[dx][0];diag_x_scan_stage_data[dx][4]<={24'd0,x_pause_state[dx]};end
          2:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][2];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][10];diag_x_scan_stage_data[dx][2]<=x_tx_used[dx][0];diag_x_scan_stage_data[dx][3]<=x_credit_restored[dx][1];diag_x_scan_stage_data[dx][4]<=0;end
          3:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][3];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][11];diag_x_scan_stage_data[dx][2]<=x_tx_used[dx][1];diag_x_scan_stage_data[dx][3]<=x_ack_pending[dx][0];diag_x_scan_stage_data[dx][4]<=0;end
          4:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][4];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][12];diag_x_scan_stage_data[dx][2]<=x_credit_balance[dx][0];diag_x_scan_stage_data[dx][3]<=x_ack_pending[dx][1];diag_x_scan_stage_data[dx][4]<=0;end
          5:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][5];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][13];diag_x_scan_stage_data[dx][2]<=x_credit_balance[dx][1];diag_x_scan_stage_data[dx][3]<=x_ack_sent[dx][0];diag_x_scan_stage_data[dx][4]<=0;end
          6:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][6];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][14];diag_x_scan_stage_data[dx][2]<=x_credit_stalls[dx];diag_x_scan_stage_data[dx][3]<=x_ack_sent[dx][1];diag_x_scan_stage_data[dx][4]<=0;end
          7:begin diag_x_scan_stage_data[dx][0]<=x_voq_highwater[dx][7];diag_x_scan_stage_data[dx][1]<=x_voq_highwater[dx][15];diag_x_scan_stage_data[dx][2]<=x_credit_consumed[dx][0];diag_x_scan_stage_data[dx][3]<=x_ack_received[dx][0];diag_x_scan_stage_data[dx][4]<=0;end
        endcase
        case(diag_x_scan_index[dx][2:0])
          0:begin diag_x_scan_stage_data[dx][5]<=x_esc_idle_no_head[dx];diag_x_scan_stage_data[dx][6]<=x_credit_rtt_last[dx][0];end
          1:begin diag_x_scan_stage_data[dx][5]<=x_esc_idle_credit[dx];diag_x_scan_stage_data[dx][6]<=x_credit_rtt_last[dx][1];end
          2:begin diag_x_scan_stage_data[dx][5]<=x_esc_idle_pause[dx];diag_x_scan_stage_data[dx][6]<=x_credit_rtt_max[dx][0];end
          3:begin diag_x_scan_stage_data[dx][5]<=x_esc_idle_tx_space[dx];diag_x_scan_stage_data[dx][6]<=x_credit_rtt_max[dx][1];end
          4:begin diag_x_scan_stage_data[dx][5]<=x_esc_idle_policy[dx];diag_x_scan_stage_data[dx][6]<=x_credit_rtt_samples[dx][0];end
          5:begin diag_x_scan_stage_data[dx][5]<=x_esc_prefetch_full[dx];diag_x_scan_stage_data[dx][6]<=x_credit_rtt_samples[dx][1];end
          6:begin diag_x_scan_stage_data[dx][5]<=x_pool_read_gap_cycles[dx];diag_x_scan_stage_data[dx][6]<=0;end
          default:begin diag_x_scan_stage_data[dx][5]<=0;diag_x_scan_stage_data[dx][6]<=0;end
        endcase
        diag_x_scan_tag[dx]<=diag_x_scan_stage_tag[dx];
        case(diag_x_scan_stage_tag[dx][5:3])
          0:diag_x_scan_data[dx]<=diag_x_scan_stage_data[dx][0];
          1:diag_x_scan_data[dx]<=diag_x_scan_stage_data[dx][1];
          2:diag_x_scan_data[dx]<=diag_x_scan_stage_data[dx][2];
          3:diag_x_scan_data[dx]<=diag_x_scan_stage_data[dx][3];
          4:diag_x_scan_data[dx]<=diag_x_scan_stage_data[dx][4];
          5:diag_x_scan_data[dx]<=diag_x_scan_stage_data[dx][5];
          6:diag_x_scan_data[dx]<=diag_x_scan_stage_data[dx][6];
          default:diag_x_scan_data[dx]<=0;
        endcase
      end
    end
  end endgenerate

  (* keep="true" *) wire [45:0] diag_status={4'd0,xfault,xempty,xini,
    sfault,sempty,sini,diag_link_sync};
  (* keep="true" *) wire [11:0] diag_s_scan_tag_packed={diag_s_scan_tag[1],diag_s_scan_tag[0]};
  (* keep="true" *) wire [63:0] diag_s_scan_data_packed={diag_s_scan_data[1],diag_s_scan_data[0]};
  (* keep="true" *) wire [11:0] diag_x_scan_tag_packed={diag_x_scan_tag[1],diag_x_scan_tag[0]};
  (* keep="true" *) wire [63:0] diag_x_scan_data_packed={diag_x_scan_data[1],diag_x_scan_data[0]};
  (* keep="true" *) wire [5:0] diag_path_scan_tag_packed=diag_path_scan_tag;
  (* keep="true" *) wire [31:0] diag_path_scan_data_packed=diag_path_scan_data;
  (* keep="true" *) wire [23:0] diag_fabric_faults=diag_fabric_fault_sync;
endmodule
