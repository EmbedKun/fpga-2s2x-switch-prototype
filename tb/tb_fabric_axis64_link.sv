`timescale 1ns/1ps
module tb_fabric_axis64_link;
  import fabric_pkg::*;
  reg core_clk=0,line_clk=0,reset=1;
  always #5 core_clk=~core_clk;
  always #1.28 line_clk=~line_clk;

  reg [FW-1:0] tx_frame=0;
  reg tx_valid=0;
  wire tx_ready;
  wire [FW-1:0] rx_frame;
  wire rx_valid;
  reg rx_ready=1;
  wire [63:0] axis_data;
  wire [7:0] axis_keep;
  wire axis_valid,axis_last,axis_user,axis_ready;
  wire bad_header,overflow;
  wire [31:0] accepted,dropped,transmitted;

  assign axis_ready=1'b1;
  fabric_axis64_link #(.RX_FIFO_DEPTH(1024),.RX_MAX_FRAME_CHUNKS(256),
    .TX_FIFO_DEPTH(512)) dut(
    .core_clk(core_clk),.reset(reset),.rx_clk(line_clk),.tx_clk(line_clk),
    .rx_tdata(axis_data),.rx_tkeep(axis_keep),.rx_tvalid(axis_valid),
    .rx_tlast(axis_last),.rx_tuser(axis_user),.tx_tdata(axis_data),
    .tx_tkeep(axis_keep),.tx_tvalid(axis_valid),.tx_tlast(axis_last),
    .tx_tuser(axis_user),.tx_tready(axis_ready),
    .core_tx_d(tx_frame),.core_tx_v(tx_valid),.core_tx_r(tx_ready),
    .core_rx_d(rx_frame),.core_rx_v(rx_valid),.core_rx_r(rx_ready),
    .rx_bad_header(bad_header),.rx_overflow(overflow),
    .rx_accepted_frames(accepted),.rx_dropped_frames(dropped),
    .tx_transmitted_frames(transmitted));

  integer expected_len=0,expected_seed=0,rx_bytes=0,received_packets=0;
  integer j,valid_bytes;
  always @(posedge core_clk) if(!reset&&rx_valid&&rx_ready) begin
    valid_bytes=0;
    for(j=0;j<32;j=j+1) if(rx_frame[256+j]) begin
      valid_bytes=valid_bytes+1;
      if(rx_frame[j*8 +:8]!==((expected_seed+rx_bytes+j)&8'hff)) begin
        $display("DATA_MISMATCH len=%0d byte=%0d got=%02x exp=%02x",
          expected_len,rx_bytes+j,rx_frame[j*8 +:8],
          (expected_seed+rx_bytes+j)&8'hff);
        $fatal(1);
      end
    end
    if(plen(rx_frame[FW-1:289])!=expected_len||
       dest(rx_frame[FW-1:289])!=2||cosid(rx_frame[FW-1:289])!=1) begin
      $display("META_MISMATCH len=%0d plen=%0d dest=%0d cos=%0d",
        expected_len,plen(rx_frame[FW-1:289]),dest(rx_frame[FW-1:289]),
        cosid(rx_frame[FW-1:289]));
      $fatal(1);
    end
    rx_bytes=rx_bytes+valid_bytes;
    if(rx_frame[288]) begin
      if(rx_bytes!=expected_len) begin
        $display("LENGTH_MISMATCH got=%0d exp=%0d",rx_bytes,expected_len);
        $fatal(1);
      end
      received_packets=received_packets+1;
      $display("PACKET_OK len=%0d seed=%0d",expected_len,expected_seed);
    end
  end

  task automatic send_packet(input integer n,input integer seed);
    integer beat,k,target;
    reg [MW-1:0] meta;
    reg [255:0] data;
    reg [31:0] keep;
    begin
      expected_len=n;expected_seed=seed;rx_bytes=0;
      target=received_packets+1;
      meta=make_meta(0,1,2,1,n,32'h12340000|seed,1);
      meta[79:64]=16'h5000+seed;
      beat=0;
      while(beat*32<n) begin
        data=0;keep=0;
        for(k=0;k<32;k=k+1) if(beat*32+k<n) begin
          data[k*8 +:8]=(seed+beat*32+k)&8'hff;
          keep[k]=1'b1;
        end
        @(negedge core_clk);
        tx_frame={meta,(beat*32+32>=n),keep,data};
        tx_valid=1;
        do @(posedge core_clk); while(!tx_ready);
        beat=beat+1;
      end
      @(negedge core_clk);tx_valid=0;tx_frame=0;
      while(received_packets<target) @(posedge core_clk);
      repeat(8) @(posedge core_clk);
    end
  endtask

  initial begin
    repeat(20) @(posedge core_clk);reset=0;
    repeat(20) @(posedge core_clk);
    send_packet(32,1);
    send_packet(60,2);
    send_packet(64,3);
    send_packet(1514,4);
    send_packet(4096,5);
    if(bad_header||overflow||dropped!=0||received_packets!=5) begin
      $display("FAIL bad=%0b overflow=%0b dropped=%0d received=%0d",
        bad_header,overflow,dropped,received_packets);
      $fatal(1);
    end
    $display("FABRIC_AXIS64_LINK_PASS packets=%0d accepted=%0d transmitted=%0d",
      received_packets,accepted,transmitted);
    $finish;
  end

  initial begin
    #2000000;
    $display("TIMEOUT");
    $fatal(1);
  end
endmodule
