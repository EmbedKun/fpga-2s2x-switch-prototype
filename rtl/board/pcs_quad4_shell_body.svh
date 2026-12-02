  wire [31:0] s_axi_awaddr[0:3],s_axi_wdata[0:3],s_axi_araddr[0:3],s_axi_rdata[0:3];
  wire [3:0] s_axi_wstrb[0:3];
  wire [1:0] s_axi_bresp[0:3],s_axi_rresp[0:3],core_speed[0:3];
  wire [3:0] s_axi_awvalid,s_axi_awready,s_axi_wvalid,s_axi_wready;
  wire [3:0] s_axi_bvalid,s_axi_bready,s_axi_arvalid,s_axi_arready,s_axi_rvalid,s_axi_rready;
  wire [3:0] restart_unused;
  genvar ai;
  generate for(ai=0;ai<4;ai=ai+1) begin:g_axi
    eth10g_lane0_axi4_lite_user_if init(
      .rx_gt_locked(gt_powergood[ai]),.stat_rx_aligned(rx_block_lock[ai]),
      .completion_status(5'b0),.restart(restart_unused[ai]),.stat_core_speed(core_speed[ai]),
      .ctl_core_speed_sel(2'b10),.gpcs_resetdone(gpcs_resetdone[ai]),.mode_change(1'b0),
      .s_axi_aclk(dclk),.s_axi_sreset(sys_reset),.s_axi_pm_tick(pm_tick),
      .s_axi_awaddr(s_axi_awaddr[ai]),.s_axi_awvalid(s_axi_awvalid[ai]),.s_axi_awready(s_axi_awready[ai]),
      .s_axi_wdata(s_axi_wdata[ai]),.s_axi_wstrb(s_axi_wstrb[ai]),.s_axi_wvalid(s_axi_wvalid[ai]),
      .s_axi_wready(s_axi_wready[ai]),.s_axi_bresp(s_axi_bresp[ai]),.s_axi_bvalid(s_axi_bvalid[ai]),
      .s_axi_bready(s_axi_bready[ai]),.s_axi_araddr(s_axi_araddr[ai]),.s_axi_arvalid(s_axi_arvalid[ai]),
      .s_axi_arready(s_axi_arready[ai]),.s_axi_rdata(s_axi_rdata[ai]),.s_axi_rresp(s_axi_rresp[ai]),
      .s_axi_rvalid(s_axi_rvalid[ai]),.s_axi_rready(s_axi_rready[ai]));
  end endgenerate

`define PCS_LANE(N) \
  .gt_rxp_in_``N(gt_rxp_in[N]),.gt_rxn_in_``N(gt_rxn_in[N]), \
  .gt_txp_out_``N(gt_txp_out[N]),.gt_txn_out_``N(gt_txn_out[N]), \
  .signal_detect_``N(1'b1),.tx_mii_clk_``N(tx_clk[N]),.rx_clk_out_``N(rx_clk[N]), \
  .s_axi_aclk_``N(dclk),.s_axi_aresetn_``N(~sys_reset), \
  .s_axi_awaddr_``N(s_axi_awaddr[N]),.s_axi_awvalid_``N(s_axi_awvalid[N]),.s_axi_awready_``N(s_axi_awready[N]), \
  .s_axi_wdata_``N(s_axi_wdata[N]),.s_axi_wstrb_``N(s_axi_wstrb[N]),.s_axi_wvalid_``N(s_axi_wvalid[N]), \
  .s_axi_wready_``N(s_axi_wready[N]),.s_axi_bresp_``N(s_axi_bresp[N]),.s_axi_bvalid_``N(s_axi_bvalid[N]), \
  .s_axi_bready_``N(s_axi_bready[N]),.s_axi_araddr_``N(s_axi_araddr[N]),.s_axi_arvalid_``N(s_axi_arvalid[N]), \
  .s_axi_arready_``N(s_axi_arready[N]),.s_axi_rdata_``N(s_axi_rdata[N]),.s_axi_rresp_``N(s_axi_rresp[N]), \
  .s_axi_rvalid_``N(s_axi_rvalid[N]),.s_axi_rready_``N(s_axi_rready[N]),.pm_tick_``N(pm_tick), \
  .rx_reset_``N(sys_reset),.user_rx_reset_``N(user_rx_reset[N]),.rxrecclkout_``N(), \
  .rx_mii_d_``N(rx_d[N]),.rx_mii_c_``N(rx_c[N]),.gmii_rxd_``N(),.gmii_rx_dv_``N(),.gmii_rx_er_``N(), \
  .stat_rx_block_lock_``N(rx_block_lock[N]),.stat_rx_framing_err_valid_``N(),.stat_rx_framing_err_``N(), \
  .stat_rx_hi_ber_``N(rx_hi_ber[N]),.stat_rx_valid_ctrl_code_``N(),.stat_rx_bad_code_``N(), \
  .stat_rx_bad_code_valid_``N(),.stat_rx_error_valid_``N(),.stat_rx_error_``N(), \
  .stat_rx_local_fault_``N(),.stat_rx_status_``N(rx_status[N]), \
  .tx_reset_``N(sys_reset),.user_tx_reset_``N(user_tx_reset[N]),.tx_mii_d_``N(tx_d[N]),.tx_mii_c_``N(tx_c[N]), \
  .gmii_txd_``N(8'b0),.gmii_tx_en_``N(1'b0),.gmii_tx_er_``N(1'b0), \
  .speed_is_10_100_``N(1'b0),.speed_is_100_``N(1'b0),.sgmii_clk_r_``N(),.sgmii_clk_f_``N(), \
  .sgmii_clk_en_``N(),.sgmii_rx_clk_r_``N(),.sgmii_rx_clk_f_``N(),.sgmii_rx_clk_en_``N(), \
  .stat_tx_local_fault_``N(),.user_reg0_``N(),.gtwiz_reset_tx_datapath_``N(1'b0), \
  .gtwiz_reset_rx_datapath_``N(1'b0),.gtpowergood_out_``N(gt_powergood[N]), \
  .gig_ethernet_pcs_pma_status_vector_``N(),.stat_core_speed_``N(core_speed[N]), \
  .gpcs_resetdone_``N(gpcs_resetdone[N]),.gt_switching_``N()

  `PCS_CORE_MODULE core(
    `PCS_LANE(0),`PCS_LANE(1),`PCS_LANE(2),`PCS_LANE(3),
    .gt_refclk_p(gt_refclk_p),.gt_refclk_n(gt_refclk_n),.gt_refclk_out(),
    .sys_reset(sys_reset),.dclk(dclk));
`undef PCS_LANE

