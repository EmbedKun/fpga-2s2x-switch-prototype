`timescale 1ns/1ps
module tb_stage1_physical_logic;
  import fabric_pkg::*;
  reg clk=0,rst=1;always #5 clk=~clk;
  reg [3:0] iv=0;wire [3:0] ir;reg [FW-1:0] id[0:3];
  wire [3:0] ov;wire [3:0] ordy=4'hf;wire [FW-1:0] od[0:3];
  wire [3:0] stv,str,srv,srr,xtv,xtr,xrv,xrr;
  wire [FW-1:0] std[0:3],srd[0:3],xtd[0:3],xrd[0:3];
  wire sini,sempty,sfault,xini,xempty,xfault;wire [31:0] occ[0:1];
  wire [31:0] scbal[0:1][0:1],scstall[0:1][0:1],sccons[0:1][0:1],screst[0:1][0:1];
  wire [31:0] sqmu[0:1][0:1],sqhw[0:1][0:1],sap[0:1][0:1],sas[0:1][0:1],sarx[0:1][0:1];
  wire [31:0] srhw[0:1],sohw[0:1],spe[0:1],sre[0:1];wire [3:0] sps[0:1];
  wire [31:0] xhw[0:1],xvu[0:1][0:15],xvhw[0:1][0:15],xtu[0:1][0:1],xcbal[0:1][0:1];
  wire [31:0] xap[0:1][0:1],xas[0:1][0:1],xarx[0:1][0:1],xcs[0:1];
  wire [31:0] xccons[0:1][0:1],xcrest[0:1][0:1];wire [7:0] xps[0:1];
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
    wire [FW-1:0] sw, xw;wire swv,swr,xwv,xwr;wire [31:0] g0,b0,g1,b1;
    fabric_link_encap se(.clk(clk),.rst(rst),.s_frame(std[l]),.s_valid(stv[l]),.s_ready(str[l]),
      .m_frame(sw),.m_valid(swv),.m_ready(swr));
    fabric_link_decap xd(.clk(clk),.rst(rst),.s_frame(sw),.s_valid(swv),.s_ready(swr),
      .m_frame(xrd[l]),.m_valid(xrv[l]),.m_ready(xrr[l]),.good_packets(g0),.bad_headers(b0),.bad_header_sticky());
    fabric_link_encap xe(.clk(clk),.rst(rst),.s_frame(xtd[l]),.s_valid(xtv[l]),.s_ready(xtr[l]),
      .m_frame(xw),.m_valid(xwv),.m_ready(xwr));
    fabric_link_decap sd(.clk(clk),.rst(rst),.s_frame(xw),.s_valid(xwv),.s_ready(xwr),
      .m_frame(srd[l]),.m_valid(srv[l]),.m_ready(srr[l]),.good_packets(g1),.bad_headers(b1),.bad_header_sticky());
  end endgenerate
  integer sent=0,received=0,errors=0,diag_sum,s_ack_sent_sum,s_ack_recv_sum;
  integer x_ack_sent_sum,x_ack_recv_sum,qmu_hwm_sum,voq_hwm_sum;meta_t meta;reg [FW-1:0] f;
  always @(posedge clk) if(ov[2]) begin
    // meta[144] records the selected physical X path and is expected to change.
    if(od[2][FW-2:0]!==f[FW-2:0]) begin $display("OUTPUT MISMATCH got=%h exp=%h",od[2],f);errors<=errors+1;end
    received<=received+1;
  end
  initial begin
    for(integer k=0;k<4;k=k+1) id[k]=0;
    repeat(8) @(posedge clk);rst=0;wait(sini&&xini);repeat(5) @(posedge clk);
    meta=make_meta(0,0,2,1,32,32'h10203040,0);f={meta,1'b1,32'hffff_ffff,pattern(meta,0)};
    @(negedge clk);id[0]=f;iv[0]=1;@(posedge clk);while(!ir[0]) @(posedge clk);
    @(negedge clk);iv[0]=0;sent=1;
    fork
      // The non-blocking profile deliberately coalesces sparse ACKs for up to
      // 512 cycles to keep in-band control overhead below the four-lane data
      // budget.  Allow both credit directions to complete that bounded timer.
      begin wait(received==1);repeat(2000) @(posedge clk);
        diag_sum=0;s_ack_sent_sum=0;s_ack_recv_sum=0;x_ack_sent_sum=0;x_ack_recv_sum=0;
        qmu_hwm_sum=0;voq_hwm_sum=0;
        for(integer s=0;s<2;s=s+1) for(integer p=0;p<2;p=p+1) begin
          diag_sum=diag_sum+sqhw[s][p]+sccons[s][p]+screst[s][p]+sap[s][p]+sas[s][p]+sarx[s][p];
          diag_sum=diag_sum+xcbal[s][p]+xap[s][p]+xas[s][p]+xarx[s][p]+xccons[s][p]+xcrest[s][p];
          s_ack_sent_sum=s_ack_sent_sum+sas[s][p];s_ack_recv_sum=s_ack_recv_sum+sarx[s][p];
          x_ack_sent_sum=x_ack_sent_sum+xas[s][p];x_ack_recv_sum=x_ack_recv_sum+xarx[s][p];
          qmu_hwm_sum=qmu_hwm_sum+sqhw[s][p];
        end
        for(integer x=0;x<2;x=x+1) begin
          diag_sum=diag_sum+xhw[x]+srhw[x]+sohw[x];
          for(integer q=0;q<16;q=q+1) begin
            diag_sum=diag_sum+xvhw[x][q];voq_hwm_sum=voq_hwm_sum+xvhw[x][q];
          end
        end
        if(diag_sum==0) begin $display("DIAGNOSTIC COUNTERS DID NOT MOVE");errors=errors+1;end
        if(sccons[0][0]+sccons[0][1]==0||screst[0][0]+screst[0][1]==0) begin
          $display("S CREDIT/ACK DIAG MISSING consumed=%0d/%0d restored=%0d/%0d",sccons[0][0],sccons[0][1],screst[0][0],screst[0][1]);errors=errors+1;end
        if(s_ack_sent_sum==0||s_ack_recv_sum==0||x_ack_sent_sum==0||x_ack_recv_sum==0) begin
          $display("ACK DIAG MISSING Ssent=%0d Srecv=%0d Xsent=%0d Xrecv=%0d",
            s_ack_sent_sum,s_ack_recv_sum,x_ack_sent_sum,x_ack_recv_sum);errors=errors+1;end
        if(xhw[0]+xhw[1]==0||srhw[0]+srhw[1]==0||sohw[0]+sohw[1]==0) begin
          $display("BUFFER HIGHWATER DIAG MISSING x=%0d/%0d re=%0d/%0d oq=%0d/%0d",xhw[0],xhw[1],srhw[0],srhw[1],sohw[0],sohw[1]);errors=errors+1;end
        if(qmu_hwm_sum==0||voq_hwm_sum==0) begin
          $display("PER-QUEUE HIGHWATER DIAG MISSING qmu=%0d voq=%0d",
            qmu_hwm_sum,voq_hwm_sum);errors=errors+1;end
        if(errors||sfault||xfault) $display("FAIL e=%0d sf=%0b xf=%0b",errors,sfault,xfault);
        else begin
          $display("DIAG credit Scons/rest=%0d/%0d Xcons/rest=%0d/%0d",
            sccons[0][0]+sccons[0][1],screst[0][0]+screst[0][1],
            xccons[0][0]+xccons[0][1]+xccons[1][0]+xccons[1][1],
            xcrest[0][0]+xcrest[0][1]+xcrest[1][0]+xcrest[1][1]);
          $display("DIAG ack Ssent/recv=%0d/%0d Xsent/recv=%0d/%0d",
            s_ack_sent_sum,s_ack_recv_sum,x_ack_sent_sum,x_ack_recv_sum);
          $display("DIAG highwater qmu=%0d xshared=%0d reorder=%0d oq=%0d",
            qmu_hwm_sum,xhw[0]+xhw[1],
            srhw[0]+srhw[1],sohw[0]+sohw[1]);
          $display("PASS physical-logic packets=%0d xocc=%0d/%0d diag_sum=%0d",received,occ[0],occ[1],diag_sum);
        end
        $finish;end
      begin repeat(20000) @(posedge clk);$display("TIMEOUT");$finish;end
    join
  end
endmodule

