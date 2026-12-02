`timescale 1ns/1ps

module x_pipeline_case #(
  parameter OVERLAP=1,
  parameter FRAME_BYTES=1518,
  parameter PACKETS=512,
  parameter WARMUP=64
);
  import fabric_pkg::*;

  reg clk=0,rst=1;
  always #5 clk=~clk;
  reg [1:0] iv=0; wire [1:0] ir;
  reg [FW-1:0] id[0:1];
  wire [1:0] ov,ctrlv; wire [1:0] ready=2'b11,ctrlr=2'b11;
  wire [FW-1:0] od[0:1],ctrld[0:1];
  wire [1:0] ackv=0,pfcv=0; wire [FW-1:0] ackd[0:1]; wire [23:0] pfcm[0:1];
  wire [7:0] paused; wire initialized,empty,fault; wire [5:0] fault_detail;
  wire [31:0] occupancy,highwater,tx_used[0:1],credit_sum[0:1];
  wire [31:0] return_pending[0:1],return_sent[0:1];
  wire [31:0] consumed[0:1],restored[0:1],voq_used[0:15],voq_highwater[0:15];
  wire [31:0] rtt_last[0:1],rtt_max[0:1],rtt_samples[0:1];
  wire [31:0] idle_no_head,idle_credit,idle_pause,idle_tx_space,idle_policy;
  wire [31:0] prefetch_full,pool_read_gap,credit_stalls;

  assign ackd[0]=0; assign ackd[1]=0;
  assign pfcm[0]=0; assign pfcm[1]=0;

  x_die #(.CELLS(8192),.TX_CELLS(256),.XS_CREDIT(8192),
    .PORT_QBYTES(50),.GTP_QBYTES(50),.OVERLAP(OVERLAP)) dut(
    .clk(clk),.rst(rst),.shaping(1'b1),.initial_seq(16'd0),
    .weight0(4'd1),.weight1(4'd3),.iv(iv),.ir(ir),.id(id),
    .ov(ov),.ready(ready),.od(od),.ctrlv(ctrlv),.ctrlr(ctrlr),.ctrld(ctrld),
    .ackv(ackv),.ackd(ackd),.pfcv(pfcv),.pfcm(pfcm),.paused(paused),
    .initialized(initialized),.empty(empty),.fault(fault),.fault_detail(fault_detail),
    .occupancy(occupancy),.highwater(highwater),.tx_used(tx_used),.credit_sum(credit_sum),
    .return_pending(return_pending),.return_sent(return_sent),.credit_stalls(credit_stalls),
    .consumed(consumed),.restored(restored),.voq_used(voq_used),.voq_highwater(voq_highwater),
    .esc_idle_no_head(idle_no_head),.esc_idle_credit(idle_credit),.esc_idle_pause(idle_pause),
    .esc_idle_tx_space(idle_tx_space),.esc_idle_policy(idle_policy),
    .esc_prefetch_full(prefetch_full),.pool_read_gap_cycles(pool_read_gap),
    .credit_rtt_last(rtt_last),.credit_rtt_max(rtt_max),.credit_rtt_samples(rtt_samples));

  integer cycles=0,sent=0,received=0,start_cycle=0,measured_bytes=0;
  real aggregate_gbps;
  always @(posedge clk) begin
    if(!rst) cycles=cycles+1;
    for(integer p=0;p<2;p=p+1) begin
      if(!rst&&ov[p]&&ready[p]&&od[p][288]&&kind(od[p][FW-1:289])==0) begin
        received=received+1;
        if(received==WARMUP) begin start_cycle=cycles;measured_bytes=0;end
        else if(received>WARMUP) measured_bytes=measured_bytes+plen(od[p][FW-1:289]);
      end
    end
  end

  task automatic send_packet(input integer packet_id);
    meta_t m; reg [FW-1:0] word; integer b;
    begin
      // Alternate destination S, line, COS and source plane so all sixteen
      // X VoQs are exercised while the two physical egresses stay balanced.
      m=make_meta(packet_id&1,(packet_id>>1)&1,packet_id&3,(packet_id>>2)&1,
                  FRAME_BYTES,packet_id,0);
      for(b=0;b<beats(m);b=b+1) begin
        word={m,(b==beats(m)-1),keep_mask(FRAME_BYTES,b),pattern(m,b)};
        @(negedge clk);id[0]=word;iv[0]=1'b1;
        @(posedge clk);while(!ir[0]) @(posedge clk);
      end
      @(negedge clk);iv[0]=0;sent=sent+1;
    end
  endtask

  initial begin
    id[0]=0;id[1]=0;
    repeat(8) @(posedge clk);rst=0;wait(initialized);repeat(8) @(posedge clk);
    for(integer n=0;n<PACKETS;n=n+1) send_packet(n);
    fork
      begin
        wait(received==PACKETS);repeat(20) @(posedge clk);
        aggregate_gbps=(measured_bytes*8.0)/((cycles-start_cycle)*10.0);
        $display("X_PIPELINE_RESULT overlap=%0d bytes=%0d packets=%0d cycles=%0d rate=%0.6fGbps",
          OVERLAP,FRAME_BYTES,received,cycles-start_cycle,aggregate_gbps);
        $display("X_PIPELINE_IDLE no_head=%0d credit=%0d pause=%0d tx_space=%0d policy=%0d prefetch_full=%0d pool_gap=%0d",
          idle_no_head,idle_credit,idle_pause,idle_tx_space,idle_policy,prefetch_full,pool_read_gap);
        if(fault) $fatal(1,"x_die fault detail=%b",fault_detail);
        if(aggregate_gbps<=0.0) $fatal(1,"invalid throughput");
        $finish;
      end
      begin repeat(2000000) @(posedge clk);$fatal(1,"timeout sent=%0d received=%0d",sent,received);end
    join
  end
endmodule

module tb_x_pipeline_serial_64;
  x_pipeline_case #(.OVERLAP(0),.FRAME_BYTES(64),.PACKETS(1024),.WARMUP(128)) c();
endmodule
module tb_x_pipeline_overlap_64;
  x_pipeline_case #(.OVERLAP(1),.FRAME_BYTES(64),.PACKETS(1024),.WARMUP(128)) c();
endmodule
module tb_x_pipeline_serial_1518;
  x_pipeline_case #(.OVERLAP(0),.FRAME_BYTES(1518)) c();
endmodule
module tb_x_pipeline_overlap_1518;
  x_pipeline_case #(.OVERLAP(1),.FRAME_BYTES(1518)) c();
endmodule
