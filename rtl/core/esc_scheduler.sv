`timescale 1ns/1ps
// X: output -> GTP (RR) -> COS (byte DRR) -> ingress plane (RR).
// OQ mode: line output -> COS (byte DRR). Tokens and deficits are separate ledgers.
module esc_scheduler #(
  parameter QUEUES=16,IS_OQ=0,MAX_BYTES=4096,QUANTUM=256,
  parameter PORT_QBYTES=25,GTP_QBYTES=15,QW=$clog2(QUEUES),REGISTER_OUTPUT=0,
  parameter REGISTER_CANDIDATES=0,
  parameter USE_GRANTS=1,GRANT_BYTES=4096,CRDT_LIMIT=16384
)(
  input wire clk,rst,input wire enable,retry,input wire [QUEUES-1:0] head_valid,
  input wire [fabric_pkg::MW-1:0] head_meta[0:QUEUES-1],
  input wire [7:0] paused,input wire [31:0] output_free[0:1],
  input wire [3:0] weight0,weight1,input wire shaping,
  output reg cmd_valid,input wire cmd_ready,output reg [QW-1:0] cmd_queue,
  output reg [63:0] granted_bytes[0:1],output reg [31:0] grants,
  output reg fault
);
  import fabric_pkg::*;
  localparam NG=IS_OQ?2:4;
  localparam NP=IS_OQ?1:2;
  reg next_port;reg gtp_rr[0:1];
  reg cos_turn[0:NG-1],new_visit[0:NG-1];
  reg plane_rr[0:NG-1][0:1];
  reg [31:0] deficit[0:NG-1][0:1];
  reg [31:0] port_tokens[0:1],gtp_tokens[0:NG-1];
  // ESC-to-ISC byte authorization.  This is distinct from link CBFC.
  reg [31:0] grant_credit[0:QUEUES-1];
  reg have,cos_have[0:1];reg [QW-1:0] cos_queue[0:1];reg cos_plane[0:1];
  integer k,g,c,p,q,port,sel_g,sel_c,sel_p,sel_len,action;
  integer cg,cc,cp,cqidx,cport;
  // Optional first arbitration stage.  It resolves the two ingress-plane
  // choices for every GTP/COS in parallel and registers only the compact
  // candidate tuple.  The following cycle performs the port/GTP/COS and
  // DRR/grant decision.  This cuts the shared-pool cached metadata -> ESC
  // decision path without changing any scheduling or accounting rule.
  reg live_valid[0:NG-1][0:1];
  reg [QW-1:0] live_queue[0:NG-1][0:1];
  reg [15:0] live_len[0:NG-1][0:1];
  reg live_plane[0:NG-1][0:1];
  reg candidate_valid[0:NG-1][0:1];
  reg [QW-1:0] candidate_queue[0:NG-1][0:1];
  reg [15:0] candidate_len[0:NG-1][0:1];
  reg candidate_plane[0:NG-1][0:1];
  // Optional decision pipeline: preserve arbitration/ledger rules, but
  // register every action (including deficit refill/rotation) before commit.
  reg decision_valid,raw_have;
  reg [QW-1:0] decision_q,raw_q;
  integer decision_g,decision_c,decision_p,decision_len,decision_action;
  integer raw_g,raw_c,raw_p,raw_len,raw_action;
  reg locked;reg [QW-1:0] locked_q;
  wire fire=cmd_valid&&cmd_ready;
  integer locked_g,locked_c,locked_p,locked_len;
  always @* begin
    for(cg=0;cg<NG;cg=cg+1) begin
      cport=IS_OQ?cg:cg/2;
      for(cc=0;cc<2;cc=cc+1) begin
        live_valid[cg][cc]=0;live_queue[cg][cc]=0;
        live_len[cg][cc]=0;live_plane[cg][cc]=0;
        for(cp=0;cp<NP;cp=cp+1) begin
          cqidx=IS_OQ ? cg*2+cc : ((plane_rr[cg][cc]+cp)%2)*8+cg*2+cc;
          if(!live_valid[cg][cc]&&head_valid[cqidx]&&!paused[cg*2+cc]&&
             output_free[cport]>=cells(head_meta[cqidx])) begin
            live_valid[cg][cc]=1;live_queue[cg][cc]=cqidx;
            live_len[cg][cc]=plen(head_meta[cqidx]);
            live_plane[cg][cc]=IS_OQ?0:(cqidx/8);
          end
        end
      end
    end
  end
  always @* begin
    cmd_valid=0;cmd_queue=0;have=0;sel_g=0;sel_c=0;sel_p=0;sel_len=0;action=0;
    for(k=0;k<NG;k=k+1) begin
      port=(next_port+(IS_OQ?k:k/2))%2;
      g=IS_OQ?port:port*2+((gtp_rr[port]+k%2)%2);
      for(c=0;c<2;c=c+1) begin
        if(REGISTER_CANDIDATES) begin
          cos_have[c]=candidate_valid[g][c];cos_queue[c]=candidate_queue[g][c];
          cos_plane[c]=candidate_plane[g][c];
        end else begin
          cos_have[c]=live_valid[g][c];cos_queue[c]=live_queue[g][c];
          cos_plane[c]=live_plane[g][c];
        end
      end
      c=cos_turn[g];
      if(!have&&(cos_have[0]||cos_have[1])) begin
        have=1;sel_g=g;sel_c=c;cmd_queue=cos_queue[c];
        sel_len=REGISTER_CANDIDATES?candidate_len[g][c]:live_len[g][c];
        sel_p=cos_plane[c];
        if(!cos_have[c]) action=1; // inactive class cannot monopolize this GTP
        else if(new_visit[g]) action=2;
        else if(deficit[g][c]<sel_len) action=3;
        else if(USE_GRANTS&&grant_credit[cos_queue[c]]<sel_len) begin
          if(grant_credit[cos_queue[c]]<CRDT_LIMIT&&
             (!shaping||(port_tokens[port]>=GRANT_BYTES*4&&gtp_tokens[g]>=GRANT_BYTES*4)))
            action=6; // ESC issues one fixed-size byte grant
          else action=5;
        end else if(USE_GRANTS||!shaping||
                    (port_tokens[port]>=sel_len*4&&
                     (IS_OQ||gtp_tokens[g]>=sel_len*4))) begin
          cmd_valid=1;action=4;
        end else action=5;
      end
    end
    if(!enable) begin have=0;cmd_valid=0;action=0;end
    raw_have=have;raw_q=cmd_queue;raw_g=sel_g;raw_c=sel_c;raw_p=sel_p;raw_len=sel_len;raw_action=action;
    if(REGISTER_OUTPUT) begin
      have=decision_valid;cmd_valid=decision_valid&&decision_action==4;
      cmd_queue=decision_q;sel_g=decision_g;sel_c=decision_c;sel_p=decision_p;sel_len=decision_len;action=decision_action;
    end
    if(locked) begin
      have=1;cmd_valid=1;action=4;cmd_queue=locked_q;
      sel_g=locked_g;sel_c=locked_c;sel_p=locked_p;sel_len=locked_len;
    end
  end
  integer j,h;integer pv,gv;
  always @(posedge clk) begin
    if(rst) begin
      next_port<=0;grants<=0;fault<=0;granted_bytes[0]<=0;granted_bytes[1]<=0;locked<=0;
      locked_q<=0;locked_g<=0;locked_c<=0;locked_p<=0;locked_len<=0;
      decision_valid<=0;decision_q<=0;decision_g<=0;decision_c<=0;decision_p<=0;decision_len<=0;decision_action<=0;
      for(j=0;j<2;j=j+1) begin port_tokens[j]<=MAX_BYTES*4;gtp_rr[j]<=0;end
      for(j=0;j<NG;j=j+1) begin
        cos_turn[j]<=0;new_visit[j]<=1;gtp_tokens[j]<=MAX_BYTES*4;
        for(h=0;h<2;h=h+1) begin
          deficit[j][h]<=0;plane_rr[j][h]<=0;
          candidate_valid[j][h]<=0;candidate_queue[j][h]<=0;
          candidate_len[j][h]<=0;candidate_plane[j][h]<=0;
        end
      end
      for(j=0;j<QUEUES;j=j+1) grant_credit[j]<=0;
    end else begin
      if(REGISTER_CANDIDATES) begin
        for(j=0;j<NG;j=j+1) begin
          for(h=0;h<2;h=h+1) begin
            if(enable) begin
              candidate_valid[j][h]<=live_valid[j][h];
              candidate_queue[j][h]<=live_queue[j][h];
              candidate_len[j][h]<=live_len[j][h];
              candidate_plane[j][h]<=live_plane[j][h];
            end else candidate_valid[j][h]<=0;
          end
        end
      end
      if(REGISTER_OUTPUT) begin
        if(!decision_valid&&!locked&&raw_have) begin
          decision_valid<=1;decision_q<=raw_q;decision_g<=raw_g;decision_c<=raw_c;
          decision_p<=raw_p;decision_len<=raw_len;decision_action<=raw_action;
        end
        if(decision_valid&&(decision_action!=4||fire||retry)) decision_valid<=0;
      end
      if(cmd_valid&&!cmd_ready&&!locked) begin
        locked<=1;locked_q<=cmd_queue;locked_g<=sel_g;locked_c<=sel_c;locked_p<=sel_p;locked_len<=sel_len;
      end
      if(fire) locked<=0;
      if(retry&&locked) begin
        locked<=0;plane_rr[sel_g][sel_c]<=!sel_p;
        deficit[sel_g][sel_c]<=0;
        cos_turn[sel_g]<=!sel_c;new_visit[sel_g]<=1;
        next_port<=!(IS_OQ?sel_g:sel_g/2);gtp_rr[IS_OQ?sel_g:sel_g/2]<=!sel_g[0];
      end
      for(j=0;j<2;j=j+1) begin
        pv=port_tokens[j]+PORT_QBYTES;
        if(shaping&&((USE_GRANTS&&have&&action==6&&
                     (IS_OQ?sel_g:sel_g/2)==j)||
                    (!USE_GRANTS&&fire&&(IS_OQ?sel_g:sel_g/2)==j)))
          pv=pv-(USE_GRANTS?GRANT_BYTES:sel_len)*4;
        port_tokens[j]<=pv>MAX_BYTES*4?MAX_BYTES*4:pv;
      end
      for(j=0;j<NG;j=j+1) begin
        gv=gtp_tokens[j]+GTP_QBYTES;
        if(shaping&&((USE_GRANTS&&have&&action==6&&sel_g==j)||
                    (!USE_GRANTS&&fire&&sel_g==j)))
          gv=gv-(USE_GRANTS?GRANT_BYTES:sel_len)*4;
        gtp_tokens[j]<=gv>MAX_BYTES*4?MAX_BYTES*4:gv;
      end
      if(have) begin
        if(action!=4||fire) begin
          next_port<=!(IS_OQ?sel_g:sel_g/2);
          gtp_rr[IS_OQ?sel_g:sel_g/2]<=!sel_g[0];
        end
        case(action)
          1:begin deficit[sel_g][sel_c]<=0;cos_turn[sel_g]<=!sel_c;new_visit[sel_g]<=1;end
          2:begin
            deficit[sel_g][sel_c]<=deficit[sel_g][sel_c]+QUANTUM*(sel_c?weight1:weight0);
            new_visit[sel_g]<=0;
          end
          3:begin cos_turn[sel_g]<=!sel_c;new_visit[sel_g]<=1;end
          4:if(fire) begin
            deficit[sel_g][sel_c]<=deficit[sel_g][sel_c]-sel_len;
            if(USE_GRANTS) grant_credit[cmd_queue]<=grant_credit[cmd_queue]-sel_len;
            plane_rr[sel_g][sel_c]<=!sel_p;
            granted_bytes[sel_c]<=granted_bytes[sel_c]+sel_len;grants<=grants+1'b1;
            // A proposal selected before PFC may finish; new proposals are gated.
            if(!head_valid[cmd_queue]) fault<=1;
          end
          5:;
          6:grant_credit[cmd_queue]<=grant_credit[cmd_queue]+GRANT_BYTES;
          default:;
        endcase
      end
      if(weight0==0||weight1==0) fault<=1;
    end
  end
endmodule
