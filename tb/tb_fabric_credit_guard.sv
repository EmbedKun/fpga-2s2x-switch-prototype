`timescale 1ns/1ps

// Demonstrate why the physical S->X CBFC window must be bounded by the
// receiver-side XGMII FIFO rather than only by the much larger X shared pool.
// A 1518-byte packet consumes ten 160-byte CBFC cells.  The non-blocking
// profile uses an 8192-group (128 KiB) physical RX FIFO with a 7168-group
// whole-frame admission threshold.  A short 512-cell burst is safe, but it
// leaves too little headroom when duplicate ACKs accumulate behind a blocked
// data frame.  The production profile therefore uses 256 cells plus a longer
// duplicate-ACK retry interval.
module tb_fabric_credit_guard;
  import fabric_pkg::*;
  // The production fabric link instantiates an 8192-group RX FIFO and reserves 1024
  // groups for whole-frame admission.  A new frame is rejected once this
  // threshold is asserted, even though the RAM itself is not yet full.
  localparam integer RX_PROG_FULL_GROUPS=8192-1024;

  reg core_clk=0,pcs_clk=0,reset=1;
  always #5 core_clk=~core_clk;
  always #1.5515 pcs_clk=~pcs_clk;

  reg [FW-1:0] tx_frame=0;
  reg tx_valid=0;
  wire tx_ready;
  wire [31:0] xgmii_d,idle_d;
  wire [3:0] xgmii_c,idle_c;
  wire [FW-1:0] rx_frame,unused_rx;
  wire rx_valid,unused_v,unused_r;
  reg rx_ready=0;
  wire tx_bad,tx_overflow,tx_underflow;
  wire rx_bad,rx_overflow,rx_underflow;
  wire [31:0] tx_rx_accepted,tx_rx_dropped,tx_rx_highwater,tx_sent;
  wire [31:0] rx_accepted,rx_dropped,rx_highwater,rx_sent;

  fabric_xgmii_link #(.RX_FIFO_DEPTH(8192)) tx_link(
    .core_clk(core_clk),.reset(reset),.rx_clk(pcs_clk),.tx_clk(pcs_clk),
    .rx_d(32'h07070707),.rx_c(4'hf),.tx_d(xgmii_d),.tx_c(xgmii_c),
    .core_tx_d(tx_frame),.core_tx_v(tx_valid),.core_tx_r(tx_ready),
    .core_rx_d(unused_rx),.core_rx_v(unused_v),.core_rx_r(1'b1),
    .rx_bad_header(tx_bad),.rx_overflow(tx_overflow),.tx_underflow(tx_underflow),
    .rx_accepted_frames(tx_rx_accepted),.rx_dropped_frames(tx_rx_dropped),
    .rx_fifo_highwater_groups(tx_rx_highwater),.tx_transmitted_frames(tx_sent));

  fabric_xgmii_link #(.RX_FIFO_DEPTH(8192)) rx_link(
    .core_clk(core_clk),.reset(reset),.rx_clk(pcs_clk),.tx_clk(pcs_clk),
    .rx_d(xgmii_d),.rx_c(xgmii_c),.tx_d(idle_d),.tx_c(idle_c),
    .core_tx_d('0),.core_tx_v(1'b0),.core_tx_r(unused_r),
    .core_rx_d(rx_frame),.core_rx_v(rx_valid),.core_rx_r(rx_ready),
    .rx_bad_header(rx_bad),.rx_overflow(rx_overflow),.tx_underflow(rx_underflow),
    .rx_accepted_frames(rx_accepted),.rx_dropped_frames(rx_dropped),
    .rx_fifo_highwater_groups(rx_highwater),.tx_transmitted_frames(rx_sent));

  integer received_packets=0,received_control=0;
  always @(posedge core_clk)
    if(!reset&&rx_valid&&rx_ready&&rx_frame[288]) begin
      if(kind(rx_frame[FW-1:289])==0) received_packets<=received_packets+1;
      else received_control<=received_control+1;
    end

  task automatic send_packet(input integer packet_id);
    meta_t m; integer beat,left;
    begin
      m=make_meta(0,0,2,packet_id&1,1518,packet_id,0);
      for(beat=0;beat<48;beat=beat+1) begin
        left=1518-beat*32;
        if(left>32) left=32;
        @(negedge core_clk);
        tx_frame={m,beat==47,keep_mask(1518,beat),pattern(m,beat)};
        tx_valid=1'b1;
        @(posedge core_clk);
        while(!tx_ready) @(posedge core_clk);
      end
      @(negedge core_clk);tx_valid=1'b0;tx_frame=0;
    end
  endtask

  task automatic send_control(input integer cumulative);
    begin
      @(negedge core_clk);
      tx_frame=control_frame(1,0,0,cumulative,0,cumulative);
      tx_valid=1'b1;
      @(posedge core_clk);
      while(!tx_ready) @(posedge core_clk);
      @(negedge core_clk);tx_valid=1'b0;tx_frame=0;
    end
  endtask

  task automatic apply_reset;
    begin
      @(negedge core_clk);reset=1;tx_valid=0;rx_ready=0;
      repeat(20) @(posedge core_clk);
      @(negedge core_clk);reset=0;
      repeat(100) @(posedge core_clk);
    end
  endtask

  integer i;
  initial begin
    // Old window: deliberately hold the receiver and inject the maximum
    // credit-qualified burst.  The physical FIFO must overflow.
    apply_reset();
    for(i=0;i<256;i=i+1) send_packet(i);
    repeat(5000) @(posedge core_clk);
    // Whole-frame admission intentionally drops at prog_full before a hard
    // FIFO overflow; therefore dropped_frames is the decisive signal while
    // overflow_sticky may remain clear.
    if(rx_dropped==0)
      $fatal(1,"OLD_WINDOW_DID_NOT_EXPOSE_DROP highwater=%0d dropped=%0d",
        rx_highwater,rx_dropped);
    $display("OLD_WINDOW_DROP_CONFIRMED sent=%0d accepted=%0d dropped=%0d highwater_groups=%0d hard_overflow=%0b",
      tx_sent,rx_accepted,rx_dropped,rx_highwater,rx_overflow);

    // New window: the worst-case no-drain burst admitted by 512 credits plus
    // independent in-band control traffic fits below the 112-KiB admission
    // boundary.  Release the receiver and require every frame to drain.
    apply_reset();
    received_packets=0;received_control=0;
    for(i=0;i<51;i=i+1) send_packet(32'h1000+i);
    for(i=0;i<64;i=i+1) send_control(i+1);
    repeat(2000) @(posedge core_clk);
    if(rx_overflow||rx_dropped!=0)
      $fatal(1,"SAFE_WINDOW_OVERFLOW highwater=%0d dropped=%0d",
        rx_highwater,rx_dropped);
    if(rx_highwater>=RX_PROG_FULL_GROUPS)
      $fatal(1,"SAFE_WINDOW_REACHED_ADMISSION_GUARD highwater=%0d threshold=%0d",
        rx_highwater,RX_PROG_FULL_GROUPS);
    rx_ready=1;
    fork
      begin
        wait(received_packets==51&&received_control==64);
        repeat(100) @(posedge core_clk);
        if(rx_bad||tx_underflow||rx_underflow)
          $fatal(1,"SAFE_WINDOW_LINK_FAULT bad=%0b txuf=%0b rxuf=%0b",
            rx_bad,tx_underflow,rx_underflow);
        $display("FABRIC_CREDIT_512_GUARD_PASS packets=%0d control=%0d accepted=%0d dropped=%0d highwater_groups=%0d",
          received_packets,received_control,rx_accepted,rx_dropped,rx_highwater);
        // Reproduce the hardware failure mechanism: 512 data credits are not
        // intrinsically unsafe, but a few hundred independent retry controls
        // queued behind a blocked data head consume the remaining reserve.
        apply_reset();
        received_packets=0;received_control=0;
        for(i=0;i<51;i=i+1) send_packet(32'h2000+i);
        for(i=0;i<512;i=i+1) send_control(i+1);
        repeat(5000) @(posedge core_clk);
        if(rx_dropped==0)
          $fatal(1,"CREDIT_512_CONTROL_BACKLOG_DID_NOT_DROP highwater=%0d threshold=%0d",
            rx_highwater,RX_PROG_FULL_GROUPS);
        $display("FABRIC_CREDIT_512_CONTROL_BACKLOG_DROP_CONFIRMED accepted=%0d dropped=%0d highwater_groups=%0d threshold=%0d",
          rx_accepted,rx_dropped,rx_highwater,RX_PROG_FULL_GROUPS);

        // The 256-cell production window remains below the admission guard
        // even with a deliberately excessive 512-control backlog.  With the
        // 10.5-ms retry interval this represents more than five seconds of
        // duplicate ACKs blocked behind one data head.
        apply_reset();
        received_packets=0;received_control=0;
        for(i=0;i<25;i=i+1) send_packet(32'h3000+i);
        for(i=0;i<512;i=i+1) send_control(i+1);
        repeat(5000) @(posedge core_clk);
        if(rx_overflow||rx_dropped!=0||rx_highwater>=RX_PROG_FULL_GROUPS)
          $fatal(1,"CREDIT_256_GUARD_FAILED highwater=%0d dropped=%0d threshold=%0d",
            rx_highwater,rx_dropped,RX_PROG_FULL_GROUPS);
        rx_ready=1;
        wait(received_packets==25&&received_control==512);
        repeat(100) @(posedge core_clk);
        $display("FABRIC_CREDIT_256_LONG_CONTROL_GUARD_PASS packets=%0d control=%0d accepted=%0d dropped=%0d highwater_groups=%0d",
          received_packets,received_control,rx_accepted,rx_dropped,rx_highwater);
        $finish;
      end
      begin
        repeat(500000) @(posedge core_clk);
        $fatal(1,"SAFE_WINDOW_DRAIN_TIMEOUT packets=%0d accepted=%0d dropped=%0d",
          received_packets,rx_accepted,rx_dropped);
      end
    join_any
  end
endmodule
