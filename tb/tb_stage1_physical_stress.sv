`timescale 1ns/1ps
module tb_stage1_physical_stress;
  import fabric_pkg::*;

  reg clk=0,rst=1; always #5 clk=~clk;
  reg [3:0] iv=0; wire [3:0] ir; reg [FW-1:0] id[0:3];
  wire [3:0] ov; reg [3:0] ordy=4'hf; wire [FW-1:0] od[0:3];
  wire [3:0] stv,str,srv,srr,xtv,xtr,xrv,xrr;
  wire [FW-1:0] std[0:3],srd[0:3],xtd[0:3],xrd[0:3];
  wire sini,sempty,sfault,xini,xempty,xfault; wire [31:0] occ[0:1];
  wire [31:0] scbal[0:1][0:1],scstall[0:1][0:1],sccons[0:1][0:1],screst[0:1][0:1];
  wire [31:0] sqmu[0:1][0:1],sqhw[0:1][0:1],sap[0:1][0:1],sas[0:1][0:1],sarx[0:1][0:1];
  wire [31:0] srhw[0:1],sohw[0:1],spe[0:1],sre[0:1]; wire [3:0] sps[0:1];
  wire [31:0] xhw[0:1],xvu[0:1][0:15],xvhw[0:1][0:15],xtu[0:1][0:1],xcbal[0:1][0:1];
  wire [31:0] xap[0:1][0:1],xas[0:1][0:1],xarx[0:1][0:1],xcs[0:1];
  wire [31:0] xccons[0:1][0:1],xcrest[0:1][0:1]; wire [7:0] xps[0:1];

  ws22_s_partition #(.QMU_CELLS(64),.REORDER_CELLS(128),.OQ_CELLS(128),.TX_CELLS(64),
    .X_CREDIT(64),.PFC_HIGH(48),.PFC_LOW(16),.PFC_GLOBAL_HIGH(96),.PFC_GLOBAL_LOW(48)) sboard(
    .clk(clk),.rst(rst),.initial_seq(0),.spray_mode(3'd4),.line_cos_paused(0),
    .iv(iv),.ir(ir),.id(id),.ov(ov),.ready(ordy),.od(od),
    .link_tx_v(stv),.link_tx_r(str),.link_tx_d(std),
    .link_rx_v(srv),.link_rx_r(srr),.link_rx_d(srd),
    .initialized(sini),.empty(sempty),.fault(sfault),
    .credit_balance(scbal),.credit_stalls(scstall),.credit_consumed(sccons),.credit_restored(screst),
    .qmu_used(sqmu),.qmu_highwater(sqhw),.ack_return_pending(sap),.ack_return_sent(sas),.ack_received(sarx),
    .reorder_highwater(srhw),.oq_highwater(sohw),.pause_events(spe),.resume_events(sre),.pause_state(sps));

  ws22_x_partition #(.X_CELLS(256),.TX_CELLS(64),.REORDER_CELLS(128),.XS_CREDIT(64)) xboard(
    .clk(clk),.rst(rst),.initial_seq(0),.link_tx_v(xtv),.link_tx_r(xtr),.link_tx_d(xtd),
    .link_rx_v(xrv),.link_rx_r(xrr),.link_rx_d(xrd),.initialized(xini),.empty(xempty),
    .fault(xfault),.occupancy(occ),.highwater(xhw),.voq_used(xvu),.voq_highwater(xvhw),
    .tx_used(xtu),.credit_balance(xcbal),.ack_return_pending(xap),.ack_return_sent(xas),
    .ack_received(xarx),.credit_stalls(xcs),.credit_consumed(xccons),.credit_restored(xcrest),.pause_state(xps));

  genvar l;
  generate for(l=0;l<4;l=l+1) begin:LINK
    wire [FW-1:0] sw,xw; wire swv,swr,xwv,xwr; wire [31:0] g0,b0,g1,b1;
    fabric_link_encap se(.clk(clk),.rst(rst),.s_frame(std[l]),.s_valid(stv[l]),.s_ready(str[l]),
      .m_frame(sw),.m_valid(swv),.m_ready(swr));
    fabric_link_decap xd(.clk(clk),.rst(rst),.s_frame(sw),.s_valid(swv),.s_ready(swr),
      .m_frame(xrd[l]),.m_valid(xrv[l]),.m_ready(xrr[l]),.good_packets(g0),.bad_headers(b0),.bad_header_sticky());
    fabric_link_encap xe(.clk(clk),.rst(rst),.s_frame(xtd[l]),.s_valid(xtv[l]),.s_ready(xtr[l]),
      .m_frame(xw),.m_valid(xwv),.m_ready(xwr));
    fabric_link_decap sd(.clk(clk),.rst(rst),.s_frame(xw),.s_valid(xwv),.s_ready(xwr),
      .m_frame(srd[l]),.m_valid(srv[l]),.m_ready(srr[l]),.good_packets(g1),.bad_headers(b1),.bad_header_sticky());
  end endgenerate

  reg [MW-1:0] packet_meta[0:16383];
  reg packet_known[0:16383],packet_seen[0:16383];
  integer packet_beat[0:16383];
  integer sent=0,received=0,checked_beats=0,errors=0;
  integer op,ctx,idx,b;
  reg [FW-1:0] got_word;
  reg [MW-1:0] got_meta,exp_meta;

  function automatic integer same_except_transport(input [FW-1:0] got,input [FW-1:0] exp);
    reg [FW-1:0] g,e;
    begin
      g=got; e=exp;
      g[FW-1]=1'b0; e[FW-1]=1'b0;          // selected X path
      g[289+79:289+64]='0; e[289+79:289+64]='0; // assigned sequence
      same_except_transport=(g===e);
    end
  endfunction

  task automatic send_packet(input integer src,input integer dst,input integer cos,
      input integer nbytes,input integer packet_id);
    meta_t m; reg [FW-1:0] word; integer b,nbeats;
    begin
      m=make_meta(src/2,src%2,dst,cos,nbytes,packet_id,0);
      packet_meta[packet_id[13:0]]=m;
      packet_known[packet_id[13:0]]=1'b1;
      packet_seen[packet_id[13:0]]=1'b0;
      packet_beat[packet_id[13:0]]=0;
      nbeats=beats(m);
      for(b=0;b<nbeats;b=b+1) begin
        word={m,(b==nbeats-1),keep_mask(nbytes,b),pattern(m,b)};
        @(negedge clk); id[src]=word; iv[src]=1'b1;
        @(posedge clk); while(!ir[src]) @(posedge clk);
        @(negedge clk); iv[src]=1'b0;
      end
      sent=sent+1;
    end
  endtask

  always @(posedge clk) if(!rst) begin
    for(op=0;op<4;op=op+1) if(ov[op]&&ordy[op]) begin
      got_word=od[op];
      got_meta=got_word[FW-1:289];
      ctx=ctx8(got_meta);
      idx=got_meta[127:96] & 14'h3fff;
      if(dest(got_meta)!=op) begin
        $display("BAD DEST output=%0d encoded=%0d",op,dest(got_meta)); errors=errors+1;
      end
      if(!packet_known[idx]) begin
        $display("UNKNOWN PACKET id=%0h ctx=%0d",got_meta[127:96],ctx); errors=errors+1;
      end else begin
        exp_meta=packet_meta[idx]; b=packet_beat[idx];
        if(!same_except_transport({got_meta,289'b0},{exp_meta,289'b0})) begin
          $display("META MISMATCH id=%0h ctx=%0d",got_meta[127:96],ctx);
          errors=errors+1;
        end
        if(got_word[255:0]!==pattern(exp_meta,b)) begin
          if(errors<6) $display("PAYLOAD MISMATCH id=%0h beat=%0d got=%h exp=%h",
            got_meta[127:96],b,got_word[255:0],pattern(exp_meta,b));
          errors=errors+1;
        end
        if(got_word[287:256]!==keep_mask(plen(exp_meta),b)) begin
          $display("KEEP MISMATCH id=%0h beat=%0d",got_meta[127:96],b); errors=errors+1;
        end
        if(got_word[288] !== (b==beats(exp_meta)-1)) begin
          $display("LAST MISMATCH id=%0h beat=%0d",got_meta[127:96],b); errors=errors+1;
        end
        if(got_word[288]) begin
          if(packet_seen[idx]) begin $display("DUPLICATE PACKET id=%0h",got_meta[127:96]);errors=errors+1;end
          packet_seen[idx]=1'b1; packet_beat[idx]=0; received=received+1;
        end else packet_beat[idx]=b+1;
      end
      checked_beats=checked_beats+1;
    end
  end

  integer i,n;
  initial begin
    for(i=0;i<4;i=i+1) id[i]=0;
    repeat(8) @(posedge clk); rst=0; wait(sini&&xini); repeat(5) @(posedge clk);

    // Route, COS and frame-size coverage under normal draining.
    for(i=0;i<32;i=i+1) begin
      case(i%6)
        0:n=64; 1:n=128; 2:n=256; 3:n=512; 4:n=1024; default:n=1518;
      endcase
      send_packet(i%4,(i*3+1)%4,i%2,n,32'h1000+i);
    end

    // Bounded burst with the destination stopped: this must build real
    // reorder/OQ occupancy and then recover without loss when ready returns.
    wait(received==sent); repeat(20) @(posedge clk);
    @(negedge clk); ordy=4'h0;
    for(i=0;i<28;i=i+1) send_packet(i%4,2,i%2,64,32'h2000+i);
    repeat(100) @(posedge clk);
    @(negedge clk); ordy=4'hf;

    fork
      begin
        wait(received==sent); repeat(1000) @(posedge clk);
        if(sfault||xfault) begin $display("FAULT sf=%0b xf=%0b",sfault,xfault);errors=errors+1;end
        if(srhw[0]+srhw[1]<16 || sohw[0]+sohw[1]<16) begin
          $display("INSUFFICIENT BACKPRESSURE COVERAGE reorder=%0d oq=%0d",srhw[0]+srhw[1],sohw[0]+sohw[1]);
          errors=errors+1;
        end
        if(errors==0) $display("PASS physical-stress packets=%0d beats=%0d reorder_hwm=%0d oq_hwm=%0d pause=%0d resume=%0d",
          received,checked_beats,srhw[0]+srhw[1],sohw[0]+sohw[1],spe[0]+spe[1],sre[0]+sre[1]);
        else $display("FAIL physical-stress errors=%0d packets=%0d/%0d",errors,received,sent);
        $finish;
      end
      begin repeat(250000) @(posedge clk); $display("TIMEOUT packets=%0d/%0d",received,sent); $finish; end
    join
  end
endmodule
