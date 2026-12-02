`timescale 1ns/1ps

// Focused regression for the external PCS RX admission boundary.
// Both instances see the same finite 1518-byte burst while the core is
// temporarily blocked.  The legacy 16-KiB reserve must reject frames at the
// measured 1024-group boundary; the Stage-1 8-KiB reserve must absorb the
// same burst without loss and then drain cleanly.
module tb_ext_rx_admission_reserve;
  import fabric_pkg::*;

  reg rx_clk=0,core_clk=0,reset=1,core_ready=0;
  always #1.5515 rx_clk=~rx_clk;  // 322.266 MHz XGMII
  always #5 core_clk=~core_clk;   // 100 MHz fabric core

  reg [31:0] rx_d=32'h07070707;
  reg [3:0]  rx_c=4'hf;
  wire old_valid,new_valid,required_valid;
  wire [FW-1:0] old_frame,new_frame,required_frame;
  wire old_overflow,old_protocol,new_overflow,new_protocol;
  wire required_overflow,required_protocol;
  wire [2:0] old_detail,new_detail,required_detail;
  wire [31:0] old_accepted,old_dropped,old_highwater;
  wire [31:0] new_accepted,new_dropped,new_highwater;
  wire [31:0] required_accepted,required_dropped,required_highwater;

  xgmii32_to_fabric_async #(
    .SOURCE_PORT(0),.FIFO_DEPTH(2048),.MAX_FRAME_CHUNKS(1024),.PRESERVE_FCS(1)
  ) legacy(
    .rx_clk(rx_clk),.core_clk(core_clk),.reset(reset),.rx_d(rx_d),.rx_c(rx_c),
    .m_valid(old_valid),.m_ready(core_ready),.m_frame(old_frame),
    .overflow_sticky(old_overflow),.protocol_error_sticky(old_protocol),
    .protocol_detail_sticky(old_detail),.accepted_frames(old_accepted),
    .dropped_frames(old_dropped),.fifo_highwater_groups(old_highwater));

  xgmii32_to_fabric_async #(
    .SOURCE_PORT(0),.FIFO_DEPTH(2048),.MAX_FRAME_CHUNKS(512),.PRESERVE_FCS(1)
  ) stage1(
    .rx_clk(rx_clk),.core_clk(core_clk),.reset(reset),.rx_d(rx_d),.rx_c(rx_c),
    .m_valid(new_valid),.m_ready(core_ready),.m_frame(new_frame),
    .overflow_sticky(new_overflow),.protocol_error_sticky(new_protocol),
    .protocol_detail_sticky(new_detail),.accepted_frames(new_accepted),
    .dropped_frames(new_dropped),.fifo_highwater_groups(new_highwater));

  xgmii32_to_fabric_async #(
    .SOURCE_PORT(0),.FIFO_DEPTH(8192),.MAX_FRAME_CHUNKS(512),.PRESERVE_FCS(1)
  ) stage1_required(
    .rx_clk(rx_clk),.core_clk(core_clk),.reset(reset),.rx_d(rx_d),.rx_c(rx_c),
    .m_valid(required_valid),.m_ready(core_ready),.m_frame(required_frame),
    .overflow_sticky(required_overflow),.protocol_error_sticky(required_protocol),
    .protocol_detail_sticky(required_detail),.accepted_frames(required_accepted),
    .dropped_frames(required_dropped),.fifo_highwater_groups(required_highwater));

  function automatic [7:0] frame_byte(input integer n,input integer id);
    begin
      case(n)
        0:frame_byte=8'h02; 1:frame_byte=0; 2:frame_byte=0;
        3:frame_byte=0; 4:frame_byte=0; 5:frame_byte=2;
        6:frame_byte=8'h0a; 7:frame_byte=0; 8:frame_byte=0;
        9:frame_byte=0; 10:frame_byte=0; 11:frame_byte=0;
        12:frame_byte=8'h88; 13:frame_byte=8'hb5;
        14:frame_byte=8'h05; 15:frame_byte=8'hea; // 1514 bytes before FCS
        16:frame_byte=0; 17:frame_byte=0;
        18:frame_byte=(id>>24)&255; 19:frame_byte=(id>>16)&255;
        20:frame_byte=(id>>8)&255; 21:frame_byte=id&255;
        default:frame_byte=(n*17+id*29)&255;
      endcase
    end
  endfunction

  function automatic [31:0] frame_fcs(input integer id);
    integer n,k;reg [31:0] crc;reg [7:0] octet;
    begin
      crc=32'hffffffff;
      for(n=0;n<1514;n=n+1) begin
        octet=frame_byte(n,id);
        for(k=0;k<8;k=k+1)
          crc=(crc[0]^octet[k])?((crc>>1)^32'hedb88320):(crc>>1);
      end
      frame_fcs=~crc;
    end
  endfunction

  task automatic send_frame(input integer id);
    integer n,b,rem;reg [31:0] w,fcs;reg [3:0] c;
    begin
      n=0;fcs=frame_fcs(id);
      @(negedge rx_clk);rx_d=32'h555555fb;rx_c=4'b0001;
      @(negedge rx_clk);rx_d=32'hd5555555;rx_c=0;
      while(n+4<=1518) begin
        w=0;
        for(b=0;b<4;b=b+1)
          w[b*8+:8]=(n+b<1514)?frame_byte(n+b,id):fcs[(n+b-1514)*8+:8];
        @(negedge rx_clk);rx_d=w;rx_c=0;n=n+4;
      end
      rem=1518-n;w=32'h07070707;c=4'hf;
      for(b=0;b<rem;b=b+1) begin
        w[b*8+:8]=(n+b<1514)?frame_byte(n+b,id):fcs[(n+b-1514)*8+:8];c[b]=0;
      end
      w[rem*8+:8]=8'hfd;c[rem]=1;
      @(negedge rx_clk);rx_d=w;rx_c=c;
      repeat(3) begin @(negedge rx_clk);rx_d=32'h07070707;rx_c=4'hf;end
    end
  endtask

  integer i;
  initial begin
    repeat(30) @(posedge core_clk);reset=0;
    repeat(30) @(posedge core_clk);

    // 13 frames occupy about 1235 16-byte groups.  This is above the legacy
    // 1024-group admission point but below the corrected 1536-group point.
    for(i=0;i<13;i=i+1) send_frame(32'h1000+i);
    repeat(20) @(posedge rx_clk);
    if(old_dropped==0) $fatal(1,"legacy reserve did not reproduce boundary");
    if(new_dropped!=0) $fatal(1,"corrected reserve dropped finite burst: %0d",new_dropped);
    if(new_highwater<=1024||new_highwater>=1536)
      $fatal(1,"corrected high-water outside expected window: %0d",new_highwater);

    core_ready=1;
    fork
      begin wait(new_accepted==13&&required_accepted==13);end
      begin repeat(200000) @(posedge core_clk);$fatal(1,"corrected FIFO drain timeout");end
    join_any disable fork;
    repeat(100) @(posedge core_clk);

    if(new_overflow||new_protocol)
      $fatal(1,"corrected FIFO fault overflow=%0b protocol=%0b detail=%b",
             new_overflow,new_protocol,new_detail);
    if(new_accepted!=13||new_dropped!=0)
      $fatal(1,"corrected conservation failure accepted=%0d dropped=%0d",
             new_accepted,new_dropped);

    // A longer finite microburst exceeds the reduced 32-KiB prototype but
    // remains below the 120-KiB admission point of the required 128-KiB FIFO.
    // This is the headroom needed to absorb real replay/credit-latency jitter
    // without changing any S/X scheduling or flow-control behavior.
    core_ready=0;
    for(i=0;i<50;i=i+1) send_frame(32'h2000+i);
    repeat(20) @(posedge rx_clk);
    if(new_dropped==0)
      $fatal(1,"32-KiB prototype did not reproduce long-burst rejection");
    if(required_dropped!=0)
      $fatal(1,"128-KiB required FIFO dropped finite burst: %0d",required_dropped);
    if(required_highwater<=1536||required_highwater>=7680)
      $fatal(1,"128-KiB high-water outside expected window: %0d",required_highwater);

    core_ready=1;
    fork
      begin wait(required_accepted==63);end
      begin repeat(400000) @(posedge core_clk);$fatal(1,"128-KiB FIFO drain timeout");end
    join_any disable fork;
    repeat(100) @(posedge core_clk);
    if(required_overflow||required_protocol||required_accepted!=63||required_dropped!=0)
      $fatal(1,"128-KiB conservation/fault failure accepted=%0d dropped=%0d overflow=%0b protocol=%0b detail=%b",
             required_accepted,required_dropped,required_overflow,required_protocol,required_detail);

    $display("EXT_RX_RESERVE_PASS legacy accepted=%0d dropped=%0d highwater=%0d prototype32 accepted=%0d dropped=%0d highwater=%0d required128 accepted=%0d dropped=%0d highwater=%0d",
      old_accepted,old_dropped,old_highwater,new_accepted,new_dropped,new_highwater,
      required_accepted,required_dropped,required_highwater);
    $finish;
  end
endmodule
