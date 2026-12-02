`timescale 1ns/1ps
// Source-S packet dispatcher. All modes share admission/selection placement.
// State is per S / destination-GTP / COS, shared by both source line ports.
// 0 packet RR, 1 packet-random, 2 X0, 3 X1, 4 equal-weight byte DRR.
// A grant irrevocably binds one pending packet. The ingress holds that path
// through QMU admission/backpressure and every beat; no credit-aware reroute.
module spray_selector #(parameter SID=0,QUANTUM=1024,SEED=0)(
  input wire clk,rst,input wire [2:0] mode,
  input wire [1:0] request,input wire [fabric_pkg::MW-1:0] meta[0:1],
  output reg [1:0] grant,output reg path,
  output reg fault
);
  import fabric_pkg::*;
  reg active,owner,source_rr;
  reg [2:0] context_id,held_mode;
  reg [15:0] length;
  reg rr[0:7],turn[0:7],new_visit[0:7];
  reg [31:0] deficit[0:7][0:1],rng[0:7];
  reg choose,found;integer p;
  wire [31:0] random_next={rng[context_id][30:0],rng[context_id][31]^rng[context_id][21]^rng[context_id][1]^rng[context_id][0]};
  always @* begin
    choose=source_rr;found=0;
    for(integer i=0;i<2;i=i+1) begin
      p=(source_rr+i)%2;
      if(!found&&request[p]) begin found=1;choose=p;end
    end
    grant=0;path=0;
    if(active) begin
      case(held_mode)
        0:begin grant[owner]=1;path=rr[context_id];end
        1:begin grant[owner]=1;path=rng[context_id][0];end
        2:begin grant[owner]=1;path=0;end
        3:begin grant[owner]=1;path=1;end
        4:begin
          path=turn[context_id];
          if(!new_visit[context_id]&&deficit[context_id][path]>=length) grant[owner]=1;
        end
        default:;
      endcase
    end
  end
  always @(posedge clk) begin
    if(rst) begin
      active<=0;owner<=0;source_rr<=0;context_id<=0;held_mode<=0;length<=0;fault<=0;
      for(integer c=0;c<8;c=c+1) begin
        rr[c]<=SID[0]^c[0];turn[c]<=SID[0]^c[0];new_visit[c]<=1;
        deficit[c][0]<=0;deficit[c][1]<=0;rng[c]<=32'h1935a7db^(SID*733+c*901)^(SEED*32'h9e3779b9);
      end
    end else if(!active) begin
      if(found) begin
        active<=1;owner<=choose;context_id<=qid8(meta[choose]);length<=plen(meta[choose]);held_mode<=mode;
        if(plen(meta[choose])==0||mode>4) fault<=1;
      end
    end else if(|grant) begin
      active<=0;source_rr<=!owner;
      if(!request[owner]) fault<=1;
      case(held_mode)
        0:rr[context_id]<=!rr[context_id];
        1:rng[context_id]<=random_next;
        4:deficit[context_id][path]<=deficit[context_id][path]-length;
        default:;
      endcase
    end else if(held_mode==4) begin
      if(new_visit[context_id]) begin
        deficit[context_id][turn[context_id]]<=deficit[context_id][turn[context_id]]+QUANTUM;
        new_visit[context_id]<=0;
      end else begin turn[context_id]<=!turn[context_id];new_visit[context_id]<=1;end
    end
  end
`ifndef SYNTHESIS
  initial if(QUANTUM<1||QUANTUM>65536) $fatal(1,"invalid spray quantum");
  always @(posedge clk) if(!rst) begin
    if(grant==2'b11) $fatal(1,"spray double grant");
    if(active&&!request[owner]) $fatal(1,"spray request withdrawn");
  end
`endif
endmodule
