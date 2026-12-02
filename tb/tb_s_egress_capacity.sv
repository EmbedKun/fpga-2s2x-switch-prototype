`timescale 1ns/1ps

// Isolate the destination-S service pipeline.  Two X-facing 10G links each
// deliver one 1518-byte packet every 123 core cycles.  Sequence numbers are
// interleaved across the two paths exactly as strict reorder expects.
module tb_s_egress_capacity;
  import fabric_pkg::*;
  localparam integer FRAME_BYTES=1518;
  localparam integer PACKETS_PER_PATH=2048;
  localparam integer FRAME_INTERVAL=123;

  reg clk=0,rst=1; always #5 clk=~clk;
  reg [1:0] iv=0; wire [1:0] ir; reg [FW-1:0] id[0:1];
  wire [1:0] ackv; wire [1:0] ackr=2'b11; wire [FW-1:0] ackd[0:1];
  wire [1:0] ov; wire [1:0] ready=2'b11; wire [FW-1:0] od[0:1];
  wire pfcv; wire [23:0] pfcm; wire [3:0] pause_state;
  wire initialized,empty,fault;
  wire [31:0] reorder_hwm,oq_hwm,hole_cycles,hole_events,hole_max;
  wire [31:0] pause_events,resume_events;

  s_egress #(.SID(0),.REORDER_CELLS(4096),.OQ_CELLS(2048),.TX_CELLS(256),
    .WINDOW(256),.ACK_THRESHOLD(64),.ACK_TIMEOUT(512),
    .ACK_RETRY_TIMEOUT(1048576),.PFC_REFRESH(65536),.PORT_QBYTES(64)) dut(
    .clk(clk),.rst(rst),.shaping(1'b1),.initial_seq(16'd0),
    .weight0(4'd1),.weight1(4'd3),.line_cos_paused(4'd0),
    .iv(iv),.ir(ir),.id(id),.ackv(ackv),.ackr(ackr),.ackd(ackd),
    .ov(ov),.ready(ready),.od(od),.pfcv(pfcv),.pfcr(1'b1),.pfcm(pfcm),
    .pause_state(pause_state),.initialized(initialized),.empty(empty),.fault(fault),
    .reorder_highwater(reorder_hwm),.oq_highwater(oq_hwm),
    .reorder_hole_cycles(hole_cycles),.reorder_hole_events(hole_events),
    .reorder_hole_max_age(hole_max),.pause_events(pause_events),.resume_events(resume_events));

  integer cycles=0,received=0,source_stalls=0,start_cycle=0;
  integer by_port[0:1];
  always @(posedge clk) begin
    if(!rst) cycles=cycles+1;
    for(integer p=0;p<2;p=p+1) begin
      if(!rst&&iv[p]&&!ir[p]) source_stalls=source_stalls+1;
      if(!rst&&ov[p]&&ready[p]&&od[p][288]) begin
        received=received+1;by_port[p]=by_port[p]+1;
        if(received==512) start_cycle=cycles;
      end
    end
  end

  task automatic source(input integer path);
    meta_t m; reg [FW-1:0] word; integer n,b,gap,dest_port,seq;
    begin
      for(n=0;n<PACKETS_PER_PATH;n=n+1) begin
        dest_port=n&1;
        // Per destination context: path 0 supplies even sequence numbers and
        // path 1 supplies odd sequence numbers.
        seq=(n/2)*2+path;
        m=make_meta(1,0,dest_port,0,FRAME_BYTES,
                    32'h71000000+(path<<20)+n,path);
        m[79:64]=seq;
        for(b=0;b<beats(m);b=b+1) begin
          word={m,(b==beats(m)-1),keep_mask(FRAME_BYTES,b),pattern(m,b)};
          @(negedge clk);id[path]=word;iv[path]=1'b1;
          @(posedge clk);while(!ir[path]) @(posedge clk);
        end
        @(negedge clk);iv[path]=1'b0;
        gap=FRAME_INTERVAL-beats(m);
        repeat(gap) @(posedge clk);
      end
    end
  endtask

  real rate;
  initial begin
    id[0]=0;id[1]=0;by_port[0]=0;by_port[1]=0;
    repeat(8) @(posedge clk);rst=0;wait(initialized);repeat(8) @(posedge clk);
    fork source(0);source(1); join
    wait(received==2*PACKETS_PER_PATH);
    rate=((received-512)*FRAME_BYTES*8.0)/((cycles-start_cycle)*10.0);
    $display("S_EGRESS_CAPACITY received=%0d p0=%0d p1=%0d rate=%0.6fGbps stalls=%0d reorder_hwm=%0d oq_hwm=%0d hole_max=%0d",
      received,by_port[0],by_port[1],rate,source_stalls,reorder_hwm,oq_hwm,hole_max);
    if(fault) $fatal(1,"s_egress fault");
    $finish;
  end
  initial begin repeat(2000000) @(posedge clk);$fatal(1,"timeout received=%0d",received);end
endmodule
