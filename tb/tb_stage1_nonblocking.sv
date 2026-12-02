`timescale 1ns/1ps

// Sustained balanced 4x10G-equivalent logical-fabric test.  The 1518-byte
// fabric frame is launched once every 123 core cycles on each ingress, which
// corresponds to 9.873 Gb/s of frame bytes per port (10 Gb/s Ethernet wire
// rate after preamble and IFG).  All S/X buffers, DRR/ESC, credits, strict
// reorder and ACK paths are active; only the already-tested PCS/CDC is omitted.
module tb_stage1_nonblocking #(
  parameter integer CALIBRATED_LINKS=0,
  parameter integer SOURCE_INTERVAL=123,
  parameter integer PACKETS_PER_PORT_PARAM=512,
  parameter integer ACK_THRESHOLD_PARAM=64,
  parameter integer ACK_TIMEOUT_PARAM=8192,
  parameter integer LINK_OVERHEAD_B=52,
  parameter integer X_CREDIT_PARAM=512,
  parameter integer XS_CREDIT_PARAM=512,
  parameter integer SPRAY_QUANTUM_PARAM=7196,
  parameter integer CONTROL_SIDEBAND=0,
  parameter integer PHYSICAL_XGMII=0,
  // Exercise the real external 10G boundary as well: a line-rate XGMII
  // source, the 128-KiB ingress CDC FIFO used by the board top, the complete
  // 2S+2X fabric, then the egress CDC/XGMII boundary and a line-rate sink.
  parameter integer EXTERNAL_XGMII=0,
  parameter integer INTERNAL_RX_FIFO_DEPTH=2048,
  parameter integer INTERNAL_IFG_WORDS=3,
  parameter integer TIMEOUT_CYCLES=2000000,
  // Add one source idle cycle every N packets.  N=25 with a base interval
  // of 123 gives 123.04 cycles: exactly one 1518-B frame plus 20 wire bytes
  // at 10 Gb/s in this 100 MHz calibrated model.
  parameter integer SOURCE_EXTRA_EVERY=0
);
  import fabric_pkg::*;
  localparam integer FRAME_BYTES=1518;
  localparam integer PACKETS_PER_PORT=PACKETS_PER_PORT_PARAM;
  localparam integer FRAME_INTERVAL=SOURCE_INTERVAL;
  localparam integer WARMUP_PACKETS=256;

  reg clk=0,rst=1; always #5 clk=~clk;
  reg pcs_clk=0; always #1.5515 pcs_clk=~pcs_clk;
  // A 32-bit 10G Ethernet client transfers 32 bits at 312.5 MHz.  Keep this
  // separate from the 322.266-MHz private GT-side model so the external
  // offered load is reported in the standard 10-Gb/s-per-port domain.
  reg ext_clk=0; always #1.6 ext_clk=~ext_clk;
  reg [3:0] iv=0; wire [3:0] ir; reg [FW-1:0] id[0:3];
  wire [3:0] dut_iv,dut_ir,dut_ov,dut_ordy;
  wire [FW-1:0] dut_id[0:3],dut_od[0:3];
  wire [3:0] ov; wire [3:0] ordy=4'hf; wire [FW-1:0] od[0:3];
  wire [31:0] ext_rx_accepted[0:3],ext_rx_dropped[0:3],ext_rx_hwm[0:3];
  wire [31:0] ext_mon_accepted[0:3],ext_mon_dropped[0:3],ext_mon_hwm[0:3];
  wire [3:0] ext_rx_overflow,ext_rx_protocol,ext_tx_underflow;
  wire [3:0] ext_mon_overflow,ext_mon_protocol,ext_src_underflow;
  wire [3:0] stv,str,srv,srr,xtv,xtr,xrv,xrr;
  wire [FW-1:0] std[0:3],srd[0:3],xtd[0:3],xrd[0:3];
  wire sini,sempty,sfault,xini,xempty,xfault;
  wire [31:0] s_credit_stalls[0:1][0:1],s_credit_balance[0:1][0:1];
  wire [31:0] s_qmu_hwm[0:1][0:1];
  wire [31:0] s_reorder_hole_cycles[0:1],s_reorder_hole_events[0:1],s_reorder_hole_max_age[0:1];
  wire [31:0] x_credit_stalls[0:1],x_credit_balance[0:1][0:1],x_occ[0:1];
  wire [31:0] x_hwm[0:1],x_no_head[0:1],x_idle_credit[0:1],x_idle_pause[0:1];
  wire [31:0] x_idle_space[0:1],x_idle_policy[0:1],x_prefetch[0:1],x_read_gap[0:1];
  wire [3:0] phys_s_bad,phys_s_overflow,phys_s_underflow;
  wire [3:0] phys_x_bad,phys_x_overflow,phys_x_underflow;
  wire [31:0] phys_s_accepted[0:3],phys_s_dropped[0:3];
  wire [31:0] phys_x_accepted[0:3],phys_x_dropped[0:3];
  // Packet-order scoreboard around each physical codec.  It compares all
  // routing/reorder fields plus the first 32 payload bytes, so a frame can be
  // accepted electrically yet still be identified as the first logical
  // corruption that would create a permanent strict-reorder hole.
  // Include both data and in-band ACK/PFC frames.  A 4096-data-frame run can
  // exceed 4096 observed link packets per lane once controls are counted.
  reg [328:0] sx_key_fifo[0:3][0:8191],xs_key_fifo[0:3][0:8191];
  integer sx_key_wr[0:3],sx_key_rd[0:3],xs_key_wr[0:3],xs_key_rd[0:3];
  reg [3:0] sx_tx_in_packet,sx_rx_in_packet,xs_tx_in_packet,xs_rx_in_packet;
  integer output_beat[0:3];
  function automatic [328:0] link_key(input [FW-1:0] f);
    meta_t km;
    begin
      km=f[FW-1:289];
      // Packet ID is not part of the compact private-link header.  The real
      // first 32 payload bytes are compared below; ID is excluded because it
      // is diagnostic metadata reconstructed heuristically by the decoder.
      link_key={3'(kind(km)),km[48],km[128],km[24],km[16],km[0],km[144],
                km[79:64],km[95:80],32'b0,f[255:0]};
    end
  endfunction
  function automatic [255:0] expected_output_data(input [FW-1:0] f,input integer beat_index);
    meta_t em;integer src,n;reg [31:0] pid;
    begin
      em=f[FW-1:289];
      if(EXTERNAL_XGMII) begin
        // The Ethernet monitor quite correctly labels a returned frame with
        // its local receive port.  Recover the original generator/sequence
        // from the immutable packet ID carried in bytes 18..21 instead of
        // treating that monitor-local metadata as the original source.
        pid=em[127:96];src=(pid>>20)&3;n=pid&20'hfffff;
        em=make_meta(src/2,src%2,(src+2)%4,n&1,FRAME_BYTES,pid,0);
      end else begin
        src=em[48]*2+em[128];n=em[79:64]*2+em[0];
        em[127:96]=32'h10000000+(src<<20)+n;
      end
      expected_output_data=source_data(em,beat_index);
    end
  endfunction
  function automatic [7:0] expected_output_byte(input [FW-1:0] f,input integer beat_index,input integer byte_index);
    reg [255:0] eb;
    begin eb=expected_output_data(f,beat_index);expected_output_byte=eb[byte_index*8+:8];end
  endfunction

  // A deterministic Ethernet-like payload for the external-XGMII test.
  // The real RX parser extracts destination, CoS, frame length and packet ID
  // from these bytes, exactly as it does for ALPS traffic on hardware.
  function automatic [255:0] external_pattern(input meta_t m,input integer b);
    reg [255:0] value;integer d,c,n;reg [31:0] pid;
    begin
      value=pattern(m,b);d=dest(m);c=cosid(m);n=plen(m)-4;pid=m[127:96];
      if(b==0) begin
        value[5*8+:8]=d[7:0];
        value[14*8+:8]=n[15:8];value[15*8+:8]=n[7:0];
        value[16*8+:8]=c[7:0];
        value[18*8+:8]=pid[31:24];value[19*8+:8]=pid[23:16];
        value[20*8+:8]=pid[15:8];value[21*8+:8]=pid[7:0];
      end
      external_pattern=value;
    end
  endfunction
  function automatic [255:0] source_data(input meta_t m,input integer b);
    begin source_data=EXTERNAL_XGMII?external_pattern(m,b):pattern(m,b);end
  endfunction

  ws22_s_partition #(.REORDER_CELLS(8192),.X_CREDIT(X_CREDIT_PARAM),
    .SPRAY_QUANTUM(SPRAY_QUANTUM_PARAM),
    .ACK_THRESHOLD(ACK_THRESHOLD_PARAM),.ACK_TIMEOUT(ACK_TIMEOUT_PARAM),.ACK_RETRY_TIMEOUT(1048576),
    .PFC_REFRESH(65536)) sboard(
    .clk(clk),.rst(rst),.initial_seq(0),.spray_mode(3'd4),.line_cos_paused(0),
    .iv(dut_iv),.ir(dut_ir),.id(dut_id),.ov(dut_ov),.ready(dut_ordy),.od(dut_od),
    .link_tx_v(stv),.link_tx_r(str),.link_tx_d(std),
    .link_rx_v(srv),.link_rx_r(srr),.link_rx_d(srd),
    .initialized(sini),.empty(sempty),.fault(sfault),
    .credit_balance(s_credit_balance),.credit_stalls(s_credit_stalls),
    .qmu_highwater(s_qmu_hwm),.reorder_hole_cycles(s_reorder_hole_cycles),
    .reorder_hole_events(s_reorder_hole_events),.reorder_hole_max_age(s_reorder_hole_max_age));

  ws22_x_partition #(.XS_CREDIT(XS_CREDIT_PARAM),.ACK_THRESHOLD(ACK_THRESHOLD_PARAM),.ACK_TIMEOUT(ACK_TIMEOUT_PARAM),
    .ACK_RETRY_TIMEOUT(1048576)) xboard(
    .clk(clk),.rst(rst),.initial_seq(0),
    .link_tx_v(xtv),.link_tx_r(xtr),.link_tx_d(xtd),
    .link_rx_v(xrv),.link_rx_r(xrr),.link_rx_d(xrd),
    .initialized(xini),.empty(xempty),.fault(xfault),
    .occupancy(x_occ),.highwater(x_hwm),.credit_balance(x_credit_balance),
    .credit_stalls(x_credit_stalls),
    .esc_idle_no_head(x_no_head),.esc_idle_credit(x_idle_credit),
    .esc_idle_pause(x_idle_pause),.esc_idle_tx_space(x_idle_space),
    .esc_idle_policy(x_idle_policy),.esc_prefetch_full(x_prefetch),
    .pool_read_gap_cycles(x_read_gap));

  // The transport codec remains in the test so metadata restoration and all
  // in-band ACK/PFC arbitration are exercised.
  genvar l;
  generate for(l=0;l<4;l=l+1) begin:LINK
    if(PHYSICAL_XGMII) begin:PHYSICAL
      wire [31:0] sx_d,xs_d;wire [3:0] sx_c,xs_c;
      // X->S carries at most XS_CREDIT worth of outstanding data per lane.
      // Keep one full credit window plus framing/control headroom in front of
      // the S reorder engine.
      fabric_xgmii_link #(.RX_FIFO_DEPTH(INTERNAL_RX_FIFO_DEPTH),.COMPACT_TRANSPORT(1),
        .IFG_WORDS(INTERNAL_IFG_WORDS)) slink(
        .core_clk(clk),.reset(rst),.rx_clk(pcs_clk),.tx_clk(pcs_clk),
        .rx_d(xs_d),.rx_c(xs_c),.tx_d(sx_d),.tx_c(sx_c),
        .core_tx_d(std[l]),.core_tx_v(stv[l]),.core_tx_r(str[l]),
        .core_rx_d(srd[l]),.core_rx_v(srv[l]),.core_rx_r(srr[l]),
        .rx_bad_header(phys_s_bad[l]),.rx_overflow(phys_s_overflow[l]),
        .tx_underflow(phys_s_underflow[l]),.rx_accepted_frames(phys_s_accepted[l]),
        .rx_dropped_frames(phys_s_dropped[l]),.rx_fifo_highwater_groups(),.tx_transmitted_frames());
      // S->X credit is 1536*160 B ~= 240 KiB per lane.  The old 8192-group
      // (128 KiB) RX FIFO could legally fill before CBFC stopped the source
      // and silently discarded whole frames.  32768 16-byte groups covers
      // the complete window and its wire/control overhead.
      fabric_xgmii_link #(.RX_FIFO_DEPTH(INTERNAL_RX_FIFO_DEPTH),.COMPACT_TRANSPORT(1),
        .IFG_WORDS(INTERNAL_IFG_WORDS)) xlink(
        .core_clk(clk),.reset(rst),.rx_clk(pcs_clk),.tx_clk(pcs_clk),
        .rx_d(sx_d),.rx_c(sx_c),.tx_d(xs_d),.tx_c(xs_c),
        .core_tx_d(xtd[l]),.core_tx_v(xtv[l]),.core_tx_r(xtr[l]),
        .core_rx_d(xrd[l]),.core_rx_v(xrv[l]),.core_rx_r(xrr[l]),
        .rx_bad_header(phys_x_bad[l]),.rx_overflow(phys_x_overflow[l]),
        .tx_underflow(phys_x_underflow[l]),.rx_accepted_frames(phys_x_accepted[l]),
        .rx_dropped_frames(phys_x_dropped[l]),.rx_fifo_highwater_groups(),.tx_transmitted_frames());
    end else if(!CALIBRATED_LINKS) begin:DIRECT
      wire [FW-1:0] sw,xw; wire swv,swr,xwv,xwr; wire [31:0] g0,b0,g1,b1;
      fabric_link_encap se(.clk(clk),.rst(rst),.s_frame(std[l]),.s_valid(stv[l]),.s_ready(str[l]),
        .m_frame(sw),.m_valid(swv),.m_ready(swr));
      fabric_link_decap xd(.clk(clk),.rst(rst),.s_frame(sw),.s_valid(swv),.s_ready(swr),
        .m_frame(xrd[l]),.m_valid(xrv[l]),.m_ready(xrr[l]),.good_packets(g0),.bad_headers(b0),.bad_header_sticky());
      fabric_link_encap xe(.clk(clk),.rst(rst),.s_frame(xtd[l]),.s_valid(xtv[l]),.s_ready(xtr[l]),
        .m_frame(xw),.m_valid(xwv),.m_ready(xwr));
      fabric_link_decap sd(.clk(clk),.rst(rst),.s_frame(xw),.s_valid(xwv),.s_ready(xwr),
        .m_frame(srd[l]),.m_valid(srv[l]),.m_ready(srr[l]),.good_packets(g1),.bad_headers(b1),.bad_header_sticky());
    end else begin:RATE_LIMITED
      // The physical link transmits the original packet plus a 32-byte WS22
      // transport header, 8-byte preamble/SFD and 12-byte IFG.  RATE_Q=50 is
      // exactly 10 Gb/s at the 100 MHz core clock.
      wire sdv,scv,sdr,scr,xdv,xcv,xdr,xcr;
      wire [FW-1:0] sdd,scd,xdd,xcd;
      wire [1:0] sx_merge_r,xs_merge_r;
      wire [FW-1:0] sx_merge_d[0:1],xs_merge_d[0:1];
      wire [31:0] sddrop,scdrop,xddrop,xcdrop;
      assign sx_merge_d[0]=sdd;assign sx_merge_d[1]=scd;
      assign xs_merge_d[0]=xdd;assign xs_merge_d[1]=xcd;
      calibrated_port #(.RATE_Q(50),.LATENCY(3),.OVERHEAD_B(LINK_OVERHEAD_B),
        .CONTROL_FREE(CONTROL_SIDEBAND),
        .RX_DEPTH(4096),.CTRL_RX_DEPTH(256)) sx(
        .clk(clk),.rst(rst),.dv(stv[l]),.dr(str[l]),.dd(std[l]),
        .cv(1'b0),.cr(),.cd('0),.ov(sdv),.ready(sdr),.od(sdd),
        .acv(scv),.acr(scr),.acd(scd),.data_drops(sddrop),.control_drops(scdrop));
      stream_arbiter sx_merge(.clk(clk),.rst(rst),.s_valid({scv,sdv}),
        .s_ready(sx_merge_r),.s_frame(sx_merge_d),.m_valid(xrv[l]),
        .m_ready(xrr[l]),.m_frame(xrd[l]),.source());
      assign sdr=sx_merge_r[0];assign scr=sx_merge_r[1];
      calibrated_port #(.RATE_Q(50),.LATENCY(3),.OVERHEAD_B(LINK_OVERHEAD_B),
        .CONTROL_FREE(CONTROL_SIDEBAND),
        .RX_DEPTH(4096),.CTRL_RX_DEPTH(256)) xs(
        .clk(clk),.rst(rst),.dv(xtv[l]),.dr(xtr[l]),.dd(xtd[l]),
        .cv(1'b0),.cr(),.cd('0),.ov(xdv),.ready(xdr),.od(xdd),
        .acv(xcv),.acr(xcr),.acd(xcd),.data_drops(xddrop),.control_drops(xcdrop));
      stream_arbiter xs_merge(.clk(clk),.rst(rst),.s_valid({xcv,xdv}),
        .s_ready(xs_merge_r),.s_frame(xs_merge_d),.m_valid(srv[l]),
        .m_ready(srr[l]),.m_frame(srd[l]),.source());
      assign xdr=xs_merge_r[0];assign xcr=xs_merge_r[1];
    end
  end endgenerate

  // External Ethernet boundary.  The source and sink use independent CDC
  // FIFOs and XGMII framing, so a pass proves that the 100-MHz fabric can
  // absorb and return four continuously busy 10G ports without relying on
  // a direct testbench handshake at the S-die boundary.
  genvar ep;
  generate for(ep=0;ep<4;ep=ep+1) begin:EXT
    if(EXTERNAL_XGMII) begin:XGMII
      wire [31:0] in_d,out_d;wire [3:0] in_c,out_c;
      wire src_ready,rx_valid,rx_ready,tx_ready,mon_valid;
      wire [FW-1:0] rx_frame,mon_frame;
      wire [2:0] rx_detail,mon_detail;
      wire [31:0] src_frames,tx_frames;

      fabric_to_xgmii32_async #(.FIFO_DEPTH(512),.IFG_WORDS(3),.GENERATE_FCS(0)) src_tx(
        .core_clk(clk),.tx_clk(ext_clk),.reset(rst),.s_frame(id[ep]),.s_valid(iv[ep]),
        .s_ready(src_ready),.tx_d(in_d),.tx_c(in_c),.underflow_sticky(ext_src_underflow[ep]),
        .transmitted_frames(src_frames));
      xgmii32_to_fabric_async #(.SOURCE_PORT(ep),.FIFO_DEPTH(8192),
        .MAX_FRAME_CHUNKS(512),.PRESERVE_FCS(1)) dut_rx(
        .rx_clk(ext_clk),.core_clk(clk),.reset(rst),.rx_d(in_d),.rx_c(in_c),
        .m_valid(rx_valid),.m_ready(rx_ready),.m_frame(rx_frame),
        .overflow_sticky(ext_rx_overflow[ep]),.protocol_error_sticky(ext_rx_protocol[ep]),
        .protocol_detail_sticky(rx_detail),.accepted_frames(ext_rx_accepted[ep]),
        .dropped_frames(ext_rx_dropped[ep]),.fifo_highwater_groups(ext_rx_hwm[ep]));
      assign ir[ep]=src_ready;assign dut_iv[ep]=rx_valid;
      assign rx_ready=dut_ir[ep];assign dut_id[ep]=rx_frame;

      fabric_to_xgmii32_async #(.FIFO_DEPTH(512),.IFG_WORDS(3),.GENERATE_FCS(0)) dut_tx(
        .core_clk(clk),.tx_clk(ext_clk),.reset(rst),.s_frame(dut_od[ep]),.s_valid(dut_ov[ep]),
        .s_ready(tx_ready),.tx_d(out_d),.tx_c(out_c),.underflow_sticky(ext_tx_underflow[ep]),
        .transmitted_frames(tx_frames));
      assign dut_ordy[ep]=tx_ready;
      xgmii32_to_fabric_async #(.SOURCE_PORT(ep),.FIFO_DEPTH(8192),
        .MAX_FRAME_CHUNKS(512),.PRESERVE_FCS(1)) line_monitor(
        .rx_clk(ext_clk),.core_clk(clk),.reset(rst),.rx_d(out_d),.rx_c(out_c),
        .m_valid(mon_valid),.m_ready(ordy[ep]),.m_frame(mon_frame),
        .overflow_sticky(ext_mon_overflow[ep]),.protocol_error_sticky(ext_mon_protocol[ep]),
        .protocol_detail_sticky(mon_detail),.accepted_frames(ext_mon_accepted[ep]),
        .dropped_frames(ext_mon_dropped[ep]),.fifo_highwater_groups(ext_mon_hwm[ep]));
      assign ov[ep]=mon_valid;assign od[ep]=mon_frame;
    end else begin:DIRECT_EXTERNAL
      assign ir[ep]=dut_ir[ep];assign dut_iv[ep]=iv[ep];assign dut_id[ep]=id[ep];
      assign dut_ordy[ep]=ordy[ep];assign ov[ep]=dut_ov[ep];assign od[ep]=dut_od[ep];
      assign ext_rx_accepted[ep]=0;assign ext_rx_dropped[ep]=0;assign ext_rx_hwm[ep]=0;
      assign ext_mon_accepted[ep]=0;assign ext_mon_dropped[ep]=0;assign ext_mon_hwm[ep]=0;
      assign ext_rx_overflow[ep]=0;assign ext_rx_protocol[ep]=0;assign ext_tx_underflow[ep]=0;
      assign ext_mon_overflow[ep]=0;assign ext_mon_protocol[ep]=0;assign ext_src_underflow[ep]=0;
    end
  end endgenerate

  integer cycles=0,sent=0,received=0,source_stall_cycles=0,dut_ingress_stall_cycles=0;
  integer start_cycle=0,rate_end_cycle=0,measured_bytes=0;
  integer accepted_in=0,sx_packets=0,xs_packets=0;
  integer sx_control_packets=0,xs_control_packets=0;
  integer sx_data_lane[0:3],sx_ctrl_lane[0:3];
  integer xs_data_lane[0:3],xs_ctrl_lane[0:3];
  integer in_start=0,sx_start=0,xs_start=0;
  integer in_end=0,sx_end=0,xs_end=0;
  integer received_by_port[0:3];
  real aggregate_gbps,aggregate_l1_gbps,input_l1_gbps;
  always @(posedge clk) begin
    // Testbench-only scoreboarding deliberately uses blocking assignments so
    // simultaneous completions on several output ports are accumulated rather
    // than collapsed into one nonblocking update.
    if(!rst) cycles=cycles+1;
    for(integer p=0;p<4;p=p+1) begin
      if(!rst&&iv[p]&&!ir[p]) source_stall_cycles=source_stall_cycles+1;
      if(!rst&&dut_iv[p]&&!dut_ir[p]) dut_ingress_stall_cycles=dut_ingress_stall_cycles+1;
      if(!rst&&dut_iv[p]&&dut_ir[p]&&dut_id[p][288]) begin
        accepted_in=accepted_in+1;
        if(accepted_in==WARMUP_PACKETS) in_start=cycles;
        if(accepted_in==4*PACKETS_PER_PORT-WARMUP_PACKETS) in_end=cycles;
      end
      if(!rst&&stv[p]&&str[p]&&std[p][288]&&kind(std[p][FW-1:289])==0) begin
        sx_packets=sx_packets+1;
        sx_data_lane[p]=sx_data_lane[p]+1;
        if(sx_packets==WARMUP_PACKETS) sx_start=cycles;
        if(sx_packets==4*PACKETS_PER_PORT) sx_end=cycles;
      end
      if(!rst&&stv[p]&&str[p]&&std[p][288]&&kind(std[p][FW-1:289])!=0) begin
        sx_control_packets=sx_control_packets+1;
        sx_ctrl_lane[p]=sx_ctrl_lane[p]+1;
      end
      if(!rst&&xtv[p]&&xtr[p]&&xtd[p][288]&&kind(xtd[p][FW-1:289])==0) begin
        xs_packets=xs_packets+1;
        xs_data_lane[p]=xs_data_lane[p]+1;
        if(xs_packets==WARMUP_PACKETS) xs_start=cycles;
        if(xs_packets==4*PACKETS_PER_PORT) xs_end=cycles;
      end
      if(!rst&&xtv[p]&&xtr[p]&&xtd[p][288]&&kind(xtd[p][FW-1:289])!=0) begin
        xs_control_packets=xs_control_packets+1;
        xs_ctrl_lane[p]=xs_ctrl_lane[p]+1;
      end
      if(!rst&&ov[p]&&ordy[p]&&od[p][288]&&kind(od[p][FW-1:289])==0) begin
        received=received+1;
        received_by_port[p]=received_by_port[p]+1;
        if(received==WARMUP_PACKETS) begin
          start_cycle=cycles;
          measured_bytes=0;
        end else if(received>WARMUP_PACKETS&&
                    received<=4*PACKETS_PER_PORT-WARMUP_PACKETS) begin
          measured_bytes=measured_bytes+plen(od[p][FW-1:289]);
        end
        if(received==4*PACKETS_PER_PORT-WARMUP_PACKETS) rate_end_cycle=cycles;
      end
      if(!rst&&ov[p]&&ordy[p]&&kind(od[p][FW-1:289])==0) begin
        for(integer ob=0;ob<32;ob=ob+1)
          if(od[p][256+ob]&&od[p][ob*8+:8]!==expected_output_byte(od[p],output_beat[p],ob))
            $fatal(1,"end-to-end payload mismatch port=%0d beat=%0d byte=%0d",p,output_beat[p],ob);
        if(od[p][288]!=(output_beat[p]==beats(od[p][FW-1:289])-1))
          $fatal(1,"end-to-end last mismatch port=%0d beat=%0d",p,output_beat[p]);
        output_beat[p]=od[p][288]?0:output_beat[p]+1;
      end
    end
    if(PHYSICAL_XGMII&&!rst&&cycles!=0&&(cycles%50000)==0)
      $display("PHYSICAL_PROGRESS cycles=%0d sent=%0d received=%0d stalls=%0d Scredit=%0d Xcredit=%0d ctrl=%0d/%0d bal=%0d,%0d,%0d,%0d xbal=%0d,%0d,%0d,%0d fault=%0b/%0b",
        cycles,sent,received,source_stall_cycles,
        s_credit_stalls[0][0]+s_credit_stalls[0][1]+s_credit_stalls[1][0]+s_credit_stalls[1][1],
        x_credit_stalls[0]+x_credit_stalls[1],sx_control_packets,xs_control_packets,
        s_credit_balance[0][0],s_credit_balance[0][1],s_credit_balance[1][0],s_credit_balance[1][1],
        x_credit_balance[0][0],x_credit_balance[0][1],
        x_credit_balance[1][0],x_credit_balance[1][1],sfault,xfault);
    if(PHYSICAL_XGMII&&!rst&&cycles!=0&&(cycles%50000)==0)
      $display("PHYSICAL_LINK sx=%0d/%0d rx=%0d,%0d,%0d,%0d xs=%0d/%0d rx=%0d,%0d,%0d,%0d err=%h/%h/%h/%h/%h/%h",
        sx_packets,sx_control_packets,
        phys_x_accepted[0],phys_x_accepted[1],phys_x_accepted[2],phys_x_accepted[3],
        xs_packets,xs_control_packets,
        phys_s_accepted[0],phys_s_accepted[1],phys_s_accepted[2],phys_s_accepted[3],
        phys_s_bad,phys_s_overflow,phys_s_underflow,
        phys_x_bad,phys_x_overflow,phys_x_underflow);
    if(PHYSICAL_XGMII&&!rst&&cycles!=0&&(cycles%50000)==0)
      $display("PHYSICAL_REORDER holes=%0d,%0d events=%0d,%0d age=%0d,%0d",
        s_reorder_hole_cycles[0],s_reorder_hole_cycles[1],
        s_reorder_hole_events[0],s_reorder_hole_events[1],
        s_reorder_hole_max_age[0],s_reorder_hole_max_age[1]);
    if(PHYSICAL_XGMII&&!rst&&(cycles==100000||cycles==150000)) begin
      $display("S0_EXPECT %0d %0d %0d %0d %0d %0d %0d %0d USED %0d %0d %0d %0d %0d %0d %0d %0d",
        sboard.S[0].egress.ex[0],sboard.S[0].egress.ex[1],
        sboard.S[0].egress.ex[2],sboard.S[0].egress.ex[3],
        sboard.S[0].egress.ex[4],sboard.S[0].egress.ex[5],
        sboard.S[0].egress.ex[6],sboard.S[0].egress.ex[7],
        sboard.S[0].egress.used[0],sboard.S[0].egress.used[1],
        sboard.S[0].egress.used[2],sboard.S[0].egress.used[3],
        sboard.S[0].egress.used[4],sboard.S[0].egress.used[5],
        sboard.S[0].egress.used[6],sboard.S[0].egress.used[7]);
      $display("S1_EXPECT %0d %0d %0d %0d %0d %0d %0d %0d USED %0d %0d %0d %0d %0d %0d %0d %0d",
        sboard.S[1].egress.ex[0],sboard.S[1].egress.ex[1],
        sboard.S[1].egress.ex[2],sboard.S[1].egress.ex[3],
        sboard.S[1].egress.ex[4],sboard.S[1].egress.ex[5],
        sboard.S[1].egress.ex[6],sboard.S[1].egress.ex[7],
        sboard.S[1].egress.used[0],sboard.S[1].egress.used[1],
        sboard.S[1].egress.used[2],sboard.S[1].egress.used[3],
        sboard.S[1].egress.used[4],sboard.S[1].egress.used[5],
        sboard.S[1].egress.used[6],sboard.S[1].egress.used[7]);
      for(integer dq=0;dq<16;dq=dq+1) begin
        if(xboard.X[0].die.hv[dq])
          $display("X0_HEAD q=%0d used=%0d seq=%0d ep=%0d ctx=%0d exp0=%0d exp1=%0d credit0=%0d credit1=%0d",
            dq,xboard.X[0].die.used[dq],xboard.X[0].die.hm[dq][79:64],
            xboard.X[0].die.hm[dq][24],ctx8(xboard.X[0].die.hm[dq]),
            xboard.X[0].die.expected[0][ctx8(xboard.X[0].die.hm[dq])],
            xboard.X[0].die.expected[1][ctx8(xboard.X[0].die.hm[dq])],
            xboard.X[0].die.credits[0][0],xboard.X[0].die.credits[1][0]);
        if(xboard.X[1].die.hv[dq])
          $display("X1_HEAD q=%0d used=%0d seq=%0d ep=%0d ctx=%0d exp0=%0d exp1=%0d credit0=%0d credit1=%0d",
            dq,xboard.X[1].die.used[dq],xboard.X[1].die.hm[dq][79:64],
            xboard.X[1].die.hm[dq][24],ctx8(xboard.X[1].die.hm[dq]),
            xboard.X[1].die.expected[0][ctx8(xboard.X[1].die.hm[dq])],
            xboard.X[1].die.expected[1][ctx8(xboard.X[1].die.hm[dq])],
            xboard.X[1].die.credits[0][0],xboard.X[1].die.credits[1][0]);
      end
      $display("X0_TX used=%0d,%0d headv=%0b,%0b headseq=%0d,%0d prefetch=%0b q=%0d stream=%0b port=%0d",
        xboard.X[0].die.tx_used[0],xboard.X[0].die.tx_used[1],
        xboard.X[0].die.tx[0].thv[0],xboard.X[0].die.tx[1].thv[0],
        xboard.X[0].die.tx[0].thm[0][79:64],xboard.X[0].die.tx[1].thm[0][79:64],
        xboard.X[0].die.prefetch_valid,xboard.X[0].die.prefetch_q,
        xboard.X[0].die.stream_active,xboard.X[0].die.active_port);
      $display("X1_TX used=%0d,%0d headv=%0b,%0b headseq=%0d,%0d prefetch=%0b q=%0d stream=%0b port=%0d",
        xboard.X[1].die.tx_used[0],xboard.X[1].die.tx_used[1],
        xboard.X[1].die.tx[0].thv[0],xboard.X[1].die.tx[1].thv[0],
        xboard.X[1].die.tx[0].thm[0][79:64],xboard.X[1].die.tx[1].thm[0][79:64],
        xboard.X[1].die.prefetch_valid,xboard.X[1].die.prefetch_q,
        xboard.X[1].die.stream_active,xboard.X[1].die.active_port);
    end
  end

  always @(posedge clk) begin
    if(rst) begin
      sx_tx_in_packet<=0;sx_rx_in_packet<=0;xs_tx_in_packet<=0;xs_rx_in_packet<=0;
      for(integer kl=0;kl<4;kl=kl+1) begin
        sx_key_wr[kl]<=0;sx_key_rd[kl]<=0;xs_key_wr[kl]<=0;xs_key_rd[kl]<=0;
      end
    end else if(PHYSICAL_XGMII) begin
      for(integer kl=0;kl<4;kl=kl+1) begin
        if(stv[kl]&&str[kl]) begin
          if(!sx_tx_in_packet[kl]) begin
            sx_key_fifo[kl][sx_key_wr[kl]]<=link_key(std[kl]);
            sx_key_wr[kl]<=sx_key_wr[kl]+1;
          end
          sx_tx_in_packet[kl]<=!std[kl][288];
        end
        if(xrv[kl]&&xrr[kl]) begin
          if(!sx_rx_in_packet[kl]) begin
            if(sx_key_rd[kl]>=sx_key_wr[kl]||
               link_key(xrd[kl])!==sx_key_fifo[kl][sx_key_rd[kl]]) begin
              $display("SX_KEY_MISMATCH lane=%0d index=%0d tx=%h rx=%h",kl,sx_key_rd[kl],
                sx_key_fifo[kl][sx_key_rd[kl]],link_key(xrd[kl]));
              $display("SX_COUNTS wr=%0d rd=%0d committed=%0d transmitted=%0d accepted=%0d dropped=%0d tx_fifo_full=%0b tx_prog_full=%0b rx_overflow=%0b",
                sx_key_wr[kl],sx_key_rd[kl],
                LINK[1].PHYSICAL.slink.tx.committed_core,
                LINK[1].PHYSICAL.slink.tx.transmitted_tx,
                LINK[1].PHYSICAL.xlink.rx.accepted_frames,
                LINK[1].PHYSICAL.xlink.rx.dropped_frames,
                LINK[1].PHYSICAL.slink.tx.fifo_full,
                LINK[1].PHYSICAL.slink.tx.fifo_prog_full,
                LINK[1].PHYSICAL.xlink.rx.overflow_sticky);
              $fatal(1,"first S-X logical link mismatch");
            end
            sx_key_rd[kl]<=sx_key_rd[kl]+1;
          end
          sx_rx_in_packet[kl]<=!xrd[kl][288];
        end
        if(xtv[kl]&&xtr[kl]) begin
          if(!xs_tx_in_packet[kl]) begin
            xs_key_fifo[kl][xs_key_wr[kl]]<=link_key(xtd[kl]);
            xs_key_wr[kl]<=xs_key_wr[kl]+1;
          end
          xs_tx_in_packet[kl]<=!xtd[kl][288];
        end
        if(srv[kl]&&srr[kl]) begin
          if(!xs_rx_in_packet[kl]) begin
            if(xs_key_rd[kl]>=xs_key_wr[kl]||
               link_key(srd[kl])!==xs_key_fifo[kl][xs_key_rd[kl]]) begin
              $display("XS_KEY_MISMATCH lane=%0d index=%0d tx=%h rx=%h",kl,xs_key_rd[kl],
                xs_key_fifo[kl][xs_key_rd[kl]],link_key(srd[kl]));
              $fatal(1,"first X-S logical link mismatch");
            end
            xs_key_rd[kl]<=xs_key_rd[kl]+1;
          end
          xs_rx_in_packet[kl]<=!srd[kl][288];
        end
      end
    end
  end

  task automatic source(input integer src);
    meta_t m; reg [FW-1:0] word; integer n,b,left,gap;
    begin
      for(n=0;n<PACKETS_PER_PORT;n=n+1) begin
        // Non-conflicting permutation: 0->2, 1->3, 2->0, 3->1.
        m=make_meta(src/2,src%2,(src+2)%4,n&1,FRAME_BYTES,
                    32'h10000000+(src<<20)+n,0);
        for(b=0;b<beats(m);b=b+1) begin
          word={m,(b==beats(m)-1),keep_mask(FRAME_BYTES,b),source_data(m,b)};
          @(negedge clk);id[src]=word;iv[src]=1'b1;
          @(posedge clk);while(!ir[src]) @(posedge clk);
        end
        @(negedge clk);iv[src]=1'b0;sent=sent+1;
        // In the external-XGMII test the line serializer, not this fabric
        // producer, defines the offered rate.  Keep its queue supplied and
        // let 1518 B + 8 B preamble + 12 B IFG establish exactly 10 Gb/s.
        gap=EXTERNAL_XGMII?0:(FRAME_INTERVAL-beats(m)+
            ((SOURCE_EXTRA_EVERY>0&&((n+1)%SOURCE_EXTRA_EVERY)==0)?1:0));
        repeat(gap) @(posedge clk);
      end
    end
  endtask

  real offered_payload_gbps;
  initial begin
    wait(!rst);repeat(TIMEOUT_CYCLES) @(posedge clk);
    $fatal(1,"global timeout sent=%0d received=%0d cycles=%0d",sent,received,cycles);
  end
  initial begin
    for(integer p=0;p<4;p=p+1) begin id[p]=0;received_by_port[p]=0;output_beat[p]=0;end
    for(integer p=0;p<4;p=p+1) begin
      sx_data_lane[p]=0;sx_ctrl_lane[p]=0;xs_data_lane[p]=0;xs_ctrl_lane[p]=0;
    end
    repeat(8) @(posedge clk);rst=0;wait(sini&&xini);repeat(16) @(posedge clk);
    fork source(0);source(1);source(2);source(3); join
    fork
      begin
        wait(received==4*PACKETS_PER_PORT);
        // Measure the central steady-state window, excluding both initial
        // pipeline fill and final drain.  Correctness still waits for and
        // checks every one of the 16,384 frames below.
        aggregate_gbps=(measured_bytes*8.0)/((rate_end_cycle-start_cycle)*10.0);
        aggregate_l1_gbps=aggregate_gbps*(FRAME_BYTES+20.0)/FRAME_BYTES;
        input_l1_gbps=((4*PACKETS_PER_PORT-2*WARMUP_PACKETS)*(FRAME_BYTES+20.0)*8.0)/
          ((in_end-in_start)*10.0);
        offered_payload_gbps=(4.0*FRAME_BYTES*8.0)/
          ((FRAME_INTERVAL+(SOURCE_EXTRA_EVERY>0?1.0/SOURCE_EXTRA_EVERY:0.0))*10.0);
        $display("NONBLOCKING_RESULT sent=%0d received=%0d cycles=%0d rate=%0.6fGbps stalls=%0d",
          sent,received,rate_end_cycle-start_cycle,aggregate_gbps,source_stall_cycles);
        $display("NONBLOCKING_L1 input=%0.6fGbps output=%0.6fGbps efficiency=%0.6f%% dut_ingress_stalls=%0d",
          input_l1_gbps,aggregate_l1_gbps,100.0*aggregate_l1_gbps/input_l1_gbps,
          dut_ingress_stall_cycles);
        if(EXTERNAL_XGMII) begin
          $display("NONBLOCKING_EXTERNAL accepted=%0d,%0d,%0d,%0d dropped=%0d,%0d,%0d,%0d hwm=%0d,%0d,%0d,%0d",
            ext_rx_accepted[0],ext_rx_accepted[1],ext_rx_accepted[2],ext_rx_accepted[3],
            ext_rx_dropped[0],ext_rx_dropped[1],ext_rx_dropped[2],ext_rx_dropped[3],
            ext_rx_hwm[0],ext_rx_hwm[1],ext_rx_hwm[2],ext_rx_hwm[3]);
          $display("NONBLOCKING_MONITOR accepted=%0d,%0d,%0d,%0d dropped=%0d,%0d,%0d,%0d hwm=%0d,%0d,%0d,%0d",
            ext_mon_accepted[0],ext_mon_accepted[1],ext_mon_accepted[2],ext_mon_accepted[3],
            ext_mon_dropped[0],ext_mon_dropped[1],ext_mon_dropped[2],ext_mon_dropped[3],
            ext_mon_hwm[0],ext_mon_hwm[1],ext_mon_hwm[2],ext_mon_hwm[3]);
        end
        $display("NONBLOCKING_PORTS p0=%0d p1=%0d p2=%0d p3=%0d Scredit_stall=%0d Xcredit_stall=%0d",
          received_by_port[0],received_by_port[1],received_by_port[2],received_by_port[3],
          s_credit_stalls[0][0]+s_credit_stalls[0][1]+s_credit_stalls[1][0]+s_credit_stalls[1][1],
          x_credit_stalls[0]+x_credit_stalls[1]);
        $display("NONBLOCKING_STAGES in=%0d/%0d sx=%0d/%0d xs=%0d/%0d out=%0d/%0d xocc=%0d/%0d",
          accepted_in,in_end-in_start,sx_packets,sx_end-sx_start,
          xs_packets,xs_end-xs_start,received,cycles-start_cycle,x_occ[0],x_occ[1]);
        $display("NONBLOCKING_CONTROL sx=%0d xs=%0d per_data=%0.6f/%0.6f",
          sx_control_packets,xs_control_packets,
          sx_control_packets*1.0/sx_packets,xs_control_packets*1.0/xs_packets);
        $display("NONBLOCKING_LANES sx_data=%0d,%0d,%0d,%0d sx_ctrl=%0d,%0d,%0d,%0d",
          sx_data_lane[0],sx_data_lane[1],sx_data_lane[2],sx_data_lane[3],
          sx_ctrl_lane[0],sx_ctrl_lane[1],sx_ctrl_lane[2],sx_ctrl_lane[3]);
        $display("NONBLOCKING_LANES xs_data=%0d,%0d,%0d,%0d xs_ctrl=%0d,%0d,%0d,%0d qmu_hwm=%0d,%0d,%0d,%0d",
          xs_data_lane[0],xs_data_lane[1],xs_data_lane[2],xs_data_lane[3],
          xs_ctrl_lane[0],xs_ctrl_lane[1],xs_ctrl_lane[2],xs_ctrl_lane[3],
          s_qmu_hwm[0][0],s_qmu_hwm[0][1],s_qmu_hwm[1][0],s_qmu_hwm[1][1]);
        $display("NONBLOCKING_X0 hwm=%0d nohead=%0d credit=%0d pause=%0d space=%0d policy=%0d prefetch=%0d readgap=%0d",
          x_hwm[0],x_no_head[0],x_idle_credit[0],x_idle_pause[0],x_idle_space[0],
          x_idle_policy[0],x_prefetch[0],x_read_gap[0]);
        $display("NONBLOCKING_X1 hwm=%0d nohead=%0d credit=%0d pause=%0d space=%0d policy=%0d prefetch=%0d readgap=%0d",
          x_hwm[1],x_no_head[1],x_idle_credit[1],x_idle_pause[1],x_idle_space[1],
          x_idle_policy[1],x_prefetch[1],x_read_gap[1]);
        if(sfault||xfault) $fatal(1,"fabric fault s=%0b x=%0b",sfault,xfault);
        if(!EXTERNAL_XGMII&&source_stall_cycles!=0)
          $fatal(1,"source backpressure at 4x10G-equivalent load");
        if(dut_ingress_stall_cycles!=0)
          $fatal(1,"2S+2X ingress backpressure at four-port line rate");
        if(EXTERNAL_XGMII&&(ext_rx_dropped[0]+ext_rx_dropped[1]+ext_rx_dropped[2]+ext_rx_dropped[3]+
                            ext_mon_dropped[0]+ext_mon_dropped[1]+ext_mon_dropped[2]+ext_mon_dropped[3])!=0)
          $fatal(1,"external XGMII boundary dropped a frame");
        if(EXTERNAL_XGMII&&(ext_rx_overflow|ext_rx_protocol|ext_tx_underflow|
                            ext_mon_overflow|ext_mon_protocol))
          $fatal(1,"external XGMII status fault rx_of=%h rx_proto=%h tx_uf=%h mon_of=%h mon_proto=%h",
            ext_rx_overflow,ext_rx_protocol,ext_tx_underflow,ext_mon_overflow,ext_mon_protocol);
        for(integer p=0;p<4;p=p+1)
          if(received_by_port[p]!=PACKETS_PER_PORT) $fatal(1,"port %0d count %0d",p,received_by_port[p]);
        if(EXTERNAL_XGMII) begin
          // The external signoff is an L1 wire-rate test.  XGMII lane
          // alignment can add a few idle bytes, so compare measured input
          // and output rather than an idealized frame-byte formula.
          if(aggregate_l1_gbps<39.8)
            $fatal(1,"external L1 output below 4x10G target: %0.6f Gb/s",aggregate_l1_gbps);
          if(aggregate_l1_gbps<input_l1_gbps*0.999)
            $fatal(1,"external throughput retention below 99.9%%: in=%0.6f out=%0.6f",
              input_l1_gbps,aggregate_l1_gbps);
        end else if(aggregate_gbps<offered_payload_gbps*0.999)
          $fatal(1,"aggregate throughput below offered target: got=%0.6f offered=%0.6f",
            aggregate_gbps,offered_payload_gbps);
        $display("PASS stage1-nonblocking%s",EXTERNAL_XGMII?"-external-4x10g":"-logical");
        $finish;
      end
      begin repeat(TIMEOUT_CYCLES) @(posedge clk);$fatal(1,"timeout sent=%0d received=%0d",sent,received);end
    join_any
  end
endmodule

module tb_stage1_nonblocking_calibrated;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(2048),.ACK_THRESHOLD_PARAM(64),.ACK_TIMEOUT_PARAM(8192)) dut();
endmodule

module tb_stage1_nonblocking_calibrated_ack128;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(2048),.ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(8192)) dut();
endmodule

module tb_stage1_nonblocking_calibrated_diag;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(512),.ACK_THRESHOLD_PARAM(64),.ACK_TIMEOUT_PARAM(8192)) dut();
endmodule

module tb_stage1_nonblocking_calibrated_compact;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(2048),.ACK_THRESHOLD_PARAM(64),.ACK_TIMEOUT_PARAM(8192),
    .LINK_OVERHEAD_B(20)) dut();
endmodule

module tb_stage1_nonblocking_calibrated_compact_ack128;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(2048),.ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(8192),
    .LINK_OVERHEAD_B(20)) dut();
endmodule

module tb_stage1_nonblocking_calibrated_compact_mtu_drr;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(2048),.ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(8192),
    .LINK_OVERHEAD_B(20),.SPRAY_QUANTUM_PARAM(1518)) dut();
endmodule

module tb_stage1_nonblocking_calibrated_compact_mtu_drr_credit1024;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(2048),.ACK_THRESHOLD_PARAM(256),.ACK_TIMEOUT_PARAM(32768),
    .LINK_OVERHEAD_B(20),.SPRAY_QUANTUM_PARAM(1518),
    .X_CREDIT_PARAM(1024),.XS_CREDIT_PARAM(1024)) dut();
endmodule

module tb_stage1_nonblocking_calibrated_compact_credit1024;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(133),
    .PACKETS_PER_PORT_PARAM(2048),.ACK_THRESHOLD_PARAM(256),.ACK_TIMEOUT_PARAM(32768),
    .LINK_OVERHEAD_B(20),.X_CREDIT_PARAM(1024),.XS_CREDIT_PARAM(1024)) dut();
endmodule

module tb_stage1_nonblocking_exact_4x10g;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(123),
    .SOURCE_EXTRA_EVERY(25),.PACKETS_PER_PORT_PARAM(4096),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(8192),
    .LINK_OVERHEAD_B(20),.CONTROL_SIDEBAND(1)) dut();
endmodule

module tb_stage1_nonblocking_exact_4x10g_xs1536;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(123),
    .SOURCE_EXTRA_EVERY(25),.PACKETS_PER_PORT_PARAM(4096),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(8192),
    .LINK_OVERHEAD_B(20),.CONTROL_SIDEBAND(1),.XS_CREDIT_PARAM(1536)) dut();
endmodule

module tb_stage1_nonblocking_exact_4x10g_physical_compact;
  tb_stage1_nonblocking #(.CALIBRATED_LINKS(1),.SOURCE_INTERVAL(123),
    .SOURCE_EXTRA_EVERY(25),.PACKETS_PER_PORT_PARAM(4096),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(8192),
    .LINK_OVERHEAD_B(12),.CONTROL_SIDEBAND(0),.XS_CREDIT_PARAM(1536)) dut();
endmodule

module tb_stage1_nonblocking_exact_4x10g_physical_padded;
  tb_stage1_nonblocking #(.PHYSICAL_XGMII(1),.SOURCE_INTERVAL(123),
    .SOURCE_EXTRA_EVERY(25),.PACKETS_PER_PORT_PARAM(2048),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(2048),
    .X_CREDIT_PARAM(1536),.XS_CREDIT_PARAM(1536),.TIMEOUT_CYCLES(500000)) dut();
endmodule

// The Quad126/Quad224 links are private fabric links rather than Ethernet
// ports exposed to a peer NIC.  Four mandatory idle bytes retain a clean
// packet boundary while providing enough private-link speedup for in-band
// cumulative credit ACKs under symmetric 4x10G load.
module tb_stage1_nonblocking_exact_4x10g_physical_ifg4;
  tb_stage1_nonblocking #(.PHYSICAL_XGMII(1),.INTERNAL_IFG_WORDS(1),
    .SOURCE_INTERVAL(123),.SOURCE_EXTRA_EVERY(25),
    .PACKETS_PER_PORT_PARAM(4096),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(2048),
    .X_CREDIT_PARAM(1536),.XS_CREDIT_PARAM(1536),
    .TIMEOUT_CYCLES(1000000)) dut();
endmodule

// End-to-end maximum-load signoff: all four external 10G XGMII/CDC
// boundaries, the complete 2S+2X datapath, both private physical-link
// codecs, strict reorder and the return Ethernet boundaries are active.
module tb_stage1_nonblocking_external_4x10g;
  tb_stage1_nonblocking #(.PHYSICAL_XGMII(1),.EXTERNAL_XGMII(1),
    .INTERNAL_IFG_WORDS(1),.INTERNAL_RX_FIFO_DEPTH(8192),
    .SOURCE_INTERVAL(123),.SOURCE_EXTRA_EVERY(25),
    .PACKETS_PER_PORT_PARAM(4096),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(2048),
    .X_CREDIT_PARAM(640),.XS_CREDIT_PARAM(640),
    .TIMEOUT_CYCLES(1500000)) dut();
endmodule

module tb_stage1_nonblocking_external_4x10g_smoke;
  tb_stage1_nonblocking #(.PHYSICAL_XGMII(1),.EXTERNAL_XGMII(1),
    .INTERNAL_IFG_WORDS(1),.INTERNAL_RX_FIFO_DEPTH(8192),
    .SOURCE_INTERVAL(123),.SOURCE_EXTRA_EVERY(25),
    .PACKETS_PER_PORT_PARAM(1024),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(2048),
    .X_CREDIT_PARAM(640),.XS_CREDIT_PARAM(640),
    .TIMEOUT_CYCLES(500000)) dut();
endmodule

// Match the ALPS long-replay load measured on the board (~9.13 Gb/s L1 per
// external port) while retaining the board's standard 12-byte fabric IFG.
// The pair isolates credit-window effects from the external CDC admission
// buffer: any source stall here is backpressure created by the 2S+2X core.
module tb_stage1_nonblocking_alps91_ifg12_credit1536;
  tb_stage1_nonblocking #(.PHYSICAL_XGMII(1),.INTERNAL_IFG_WORDS(3),
    .SOURCE_INTERVAL(135),.PACKETS_PER_PORT_PARAM(1024),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(2048),
    .X_CREDIT_PARAM(1536),.XS_CREDIT_PARAM(1536),
    .TIMEOUT_CYCLES(400000)) dut();
endmodule

module tb_stage1_nonblocking_alps91_ifg12_credit2560;
  tb_stage1_nonblocking #(.PHYSICAL_XGMII(1),.INTERNAL_IFG_WORDS(3),
    .SOURCE_INTERVAL(135),.PACKETS_PER_PORT_PARAM(1024),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(2048),
    .X_CREDIT_PARAM(2560),.XS_CREDIT_PARAM(1536),
    .TIMEOUT_CYCLES(400000)) dut();
endmodule

module tb_stage1_nonblocking_alps91_ifg4_credit2560;
  tb_stage1_nonblocking #(.PHYSICAL_XGMII(1),.INTERNAL_IFG_WORDS(1),
    .SOURCE_INTERVAL(135),.PACKETS_PER_PORT_PARAM(1024),
    .ACK_THRESHOLD_PARAM(128),.ACK_TIMEOUT_PARAM(2048),
    .X_CREDIT_PARAM(2560),.XS_CREDIT_PARAM(1536),
    .TIMEOUT_CYCLES(400000)) dut();
endmodule
