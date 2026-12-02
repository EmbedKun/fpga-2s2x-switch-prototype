`timescale 1ns/1ps
// ACK_MODE: 0 independent control TX, 1 shared port TX FIFO, 2 ordinary data VoQ.
// All modes use the same data pool/ESC/credits/physical port. Only X's return ACK
// placement changes; destination S's return path stays the control baseline.
module x_die #(parameter XID=0,CELLS=4096,TX_CELLS=128,CONTROL_RESERVE=64,
 REORDER_CELLS=2048,XS_CREDIT=307,MAX_BYTES=4096,ESC_QUANTUM=4096,WINDOW=256,
 ACK_MODE=0,ACK_THRESHOLD=32,ACK_TIMEOUT=64,ACK_RETRY_TIMEOUT=65536,
 ACK_USES_CREDIT=0,PORT_QBYTES=25,GTP_QBYTES=15,OVERLAP=1,
 // Reserve CBFC units on every X->S path for the exact packet currently
 // expected by strict reorder.  Without this escape window, later sequence
 // numbers can consume all shared credit and prevent the hole-closing packet
 // from ever leaving X.
 ESCAPE_CREDIT=16)(
 input wire clk,rst,shaping,input wire [15:0] initial_seq,input wire [3:0] weight0,weight1,
 input wire [1:0] iv,output wire [1:0] ir,input wire [fabric_pkg::FW-1:0] id[0:1],
 output wire [1:0] ov,input wire [1:0] ready,output wire [fabric_pkg::FW-1:0] od[0:1],
 output wire [1:0] ctrlv,input wire [1:0] ctrlr,output wire [fabric_pkg::FW-1:0] ctrld[0:1],
 input wire [1:0] ackv,input wire [fabric_pkg::FW-1:0] ackd[0:1],
 input wire [1:0] pfcv,input wire [23:0] pfcm[0:1],
 output reg [7:0] paused,output wire initialized,empty,fault,output wire [5:0] fault_detail,
 output wire [31:0] occupancy,highwater,tx_used[0:1],credit_sum[0:1],
 output wire [31:0] return_pending[0:1],return_sent[0:1],
 output reg [31:0] credit_stalls,output wire [31:0] consumed[0:1],restored[0:1],
 output wire [31:0] voq_used[0:15],output reg [31:0] voq_highwater[0:15],
 output reg [31:0] esc_idle_no_head,esc_idle_credit,esc_idle_pause,
 output reg [31:0] esc_idle_tx_space,esc_idle_policy,esc_prefetch_full,
 output reg [31:0] pool_read_gap_cycles,
 output wire [31:0] credit_rtt_last[0:1],credit_rtt_max[0:1],credit_rtt_samples[0:1]
);
 import fabric_pkg::*;
 wire dv,dr;wire [FW-1:0] dd;
 stream_arbiter data_arb(.clk(clk),.rst(rst),.s_valid(iv),.s_ready(ir),.s_frame(id),.m_valid(dv),.m_ready(dr),.m_frame(dd));
 wire [1:0] gv,gr,rv,rr,ae,fe;wire [FW-1:0] gd[0:1],rd[0:1];
 wire rc,rp;wire [MW-1:0] rm;wire [15:0] zeroex[0:0];assign zeroex[0]=0;
 genvar g;
 generate for(g=0;g<2;g=g+1) begin: ackgen
   wire [FW-1:0] raw_ack;
   // Model return traffic as arriving from the opposite S-facing ingress.
   // Mode 2 therefore REALLY shares an existing business VoQ (dest S g,
   // line 0, COS 0), not merely an otherwise-empty control-only queue.
   assign gd[g]={raw_ack[FW-1:338],(g==0),raw_ack[336:0]};
   credit_return #(.TARGET(g),.THRESHOLD(ACK_THRESHOLD),.TIMEOUT(ACK_TIMEOUT),
     .RETRY_TIMEOUT(ACK_RETRY_TIMEOUT)) ret(
     .clk(clk),.rst(rst),.release_valid(rp&&kind(rm)==0&&rm[48]==g),
     .release_cells(16'(cbfc_cells(rm))),.release_context(3'b0),.expected(zeroex),
     .valid(gv[g]),.ready(gr[g]),.frame(raw_ack),.idle(ae[g]),.pending_cells(return_pending[g]),.sent(return_sent[g]));
   control_fifo pending(.clk(clk),.rst(rst),.iv(gv[g]),.ir(gr[g]),.id(gd[g]),.ov(rv[g]),.ready(rr[g]),.od(rd[g]),.empty(fe[g]));
 end endgenerate
 wire av,ar;wire [FW-1:0] ad;wire ap;
 wire [1:0] ajr;
 stream_arbiter ack_arb(.clk(clk),.rst(rst),.s_valid(rv),.s_ready(ajr),.s_frame(rd),.m_valid(av),.m_ready(ar),.m_frame(ad),.source(ap));
 wire pv_in,pr_in;wire [FW-1:0] pd_in;wire mixsrc;wire [1:0] mixr;
 wire [FW-1:0] mixd[0:1];assign mixd[0]=dd;assign mixd[1]=ad;
 integer ctrl_occupied;
 stream_arbiter mix(.clk(clk),.rst(rst),.s_valid({av&&ACK_MODE==2&&ctrl_occupied<CONTROL_RESERVE,dv}),.s_ready(mixr),.s_frame(mixd),
   .m_valid(pv_in),.m_ready(pr_in),.m_frame(pd_in),.source(mixsrc));
 assign dr=mixr[0];assign ar=mixr[1]&&ACK_MODE==2&&ctrl_occupied<CONTROL_RESERVE;
 wire [3:0] iq={pd_in[337],pd_in[313],pd_in[305],pd_in[289]};
 wire [15:0] hv;wire [MW-1:0] hm[0:15];wire cv,cr,pv,pr,pi,pe,pf;
 wire [3:0] cq,escq;wire [FW-1:0] pd;wire [31:0] freecells,used[0:15];
 packet_bank #(.CELLS(CELLS),.QUEUES(16)) pool(
   .clk(clk),.rst(rst),.initial_seq(initial_seq),.iv(pv_in),.ir(pr_in),.id(pd_in),.iq(iq),.hv(hv),.hm(hm),
   .cv(cv),.cr(cr),.cq(cq),.ov(pv),.ready(pr),.unused(1'b0),.od(pd),.initialized(pi),.empty(pe),.fault(pf),
   .free_cells(freecells),.used(used),.rc(rc),.rp(rp),.rm(rm),.highwater(highwater));
 assign occupancy=CELLS-freecells;
 generate for(g=0;g<16;g=g+1) begin: voq_diag
   assign voq_used[g]=used[g];
 end endgenerate
 always @(posedge clk) begin
   if(rst) begin
     for(integer q=0;q<16;q=q+1) voq_highwater[q]<=0;
   end else begin
     for(integer q=0;q<16;q=q+1)
       if(used[q]>voq_highwater[q]) voq_highwater[q]<=used[q];
   end
 end
 always @(posedge clk) begin
   if(rst) ctrl_occupied<=0;
   else ctrl_occupied<=ctrl_occupied+(pv_in&&pr_in&&kind(pd_in[FW-1:289])!=0)-(rc&&kind(rm)!=0);
 end
 // One-entry look-ahead queue.  ESC may reserve the next packet while the
 // current packet is still streaming from the shared pool.  The packet_bank
 // itself remains single-reader; overlap is limited to scheduling/ledger work
 // and therefore cannot reorder payload beats.
 reg prefetch_valid,stream_active;
 reg [3:0] prefetch_q;
 reg prefetch_port,active_port;
 wire [MW-1:0] esc_selected=hm[escq];
 wire [31:0] credits[0:1][0:7];wire [15:0] expected[0:1][0:7];wire [1:0] wf;
 wire escv,escr,sf;wire [1:0] txini,txempty,txfault;
 wire reserve_fire=escv&&escr;
 wire issue_fire=prefetch_valid&&!stream_active&&cr;
 wire charge=kind(esc_selected)==0||ACK_USES_CREDIT;
 generate for(g=0;g<2;g=g+1) begin: window
   // Scheme-2.2 shared-only profile: all eight contexts on one physical
   // X->S link draw from one 160-byte-cell credit pool.
   credit_window #(.CONTEXTS(8),.INITIAL(XS_CREDIT),.SHARED(1)) ledger(
     .clk(clk),.rst(rst),.initial_seq(initial_seq),.debit(reserve_fire&&esc_selected[24]==g&&charge),
     .debit_context(3'(ctx8(esc_selected))),.debit_cells(16'(cbfc_cells(esc_selected))),.ack_valid(ackv[g]),.ack_frame(ackd[g]),
     .available(credits[g]),.expected(expected[g]),.consumed(consumed[g]),.restored(restored[g]),.fault(wf[g]),
     .rtt_last(credit_rtt_last[g]),.rtt_max(credit_rtt_max[g]),.rtt_samples(credit_rtt_samples[g]));
   assign credit_sum[g]=credits[g][0];
 end endgenerate
 wire [31:0] txfree[0:1];
 reg [15:0] eligible;reg waiting;integer ep,ctx,delta;
 reg any_head,any_credit_eligible,any_unpaused,any_tx_space;
 always @* begin
   eligible=0;waiting=0;any_head=0;any_credit_eligible=0;any_unpaused=0;any_tx_space=0;
   for(integer q=0;q<16;q=q+1) begin
     ep=hm[q][24];ctx=ctx8(hm[q]);delta=(hm[q][79:64]-expected[ep][ctx])&65535;
     if(hv[q]) begin
       any_head=1;
       if(kind(hm[q])!=0&&(!ACK_USES_CREDIT||credits[ep][ctx]>=cbfc_cells(hm[q]))) eligible[q]=1;
       else if(kind(hm[q])==0&&delta<WINDOW&&
               ((delta==0&&credits[ep][ctx]>=cbfc_cells(hm[q]))||
                (delta!=0&&credits[ep][ctx]>=cbfc_cells(hm[q])+ESCAPE_CREDIT))) eligible[q]=1;
       else waiting=1;
       if(eligible[q]) begin
         any_credit_eligible=1;
         if(!paused[q[2:0]]) begin
           any_unpaused=1;
           if(txfree[ep]>=cells(hm[q])) any_tx_space=1;
         end
       end
     end
   end
 end
 esc_scheduler #(.MAX_BYTES(MAX_BYTES),.QUANTUM(ESC_QUANTUM),.PORT_QBYTES(PORT_QBYTES),
   .GTP_QBYTES(GTP_QBYTES),.REGISTER_OUTPUT(1),.REGISTER_CANDIDATES(1)) esc(
   .clk(clk),.rst(rst),.enable(!prefetch_valid&&(OVERLAP||!stream_active)),.retry(1'b0),.head_valid(eligible),.head_meta(hm),.paused(paused),
   .output_free(txfree),.weight0(weight0),.weight1(weight1),.shaping(shaping),
   .cmd_valid(escv),.cmd_ready(escr),.cmd_queue(escq),.fault(sf));
 assign cq=prefetch_q;assign cv=prefetch_valid&&!stream_active;
 assign escr=!prefetch_valid;
 wire [1:0] poolready;
 assign pr=stream_active&&poolready[active_port];
 always @(posedge clk) begin
   if(rst) begin
     prefetch_valid<=0;stream_active<=0;prefetch_q<=0;prefetch_port<=0;active_port<=0;
     credit_stalls<=0;paused<=0;
     esc_idle_no_head<=0;esc_idle_credit<=0;esc_idle_pause<=0;
     esc_idle_tx_space<=0;esc_idle_policy<=0;esc_prefetch_full<=0;
     pool_read_gap_cycles<=0;
   end
   else begin
     if(waiting) credit_stalls<=credit_stalls+1;
     for(integer p=0;p<2;p=p+1) if(pfcv[p]) paused[pfcm[p][3:1]]<=pfcm[p][0];
     if(reserve_fire) begin
       prefetch_valid<=1;prefetch_q<=escq;prefetch_port<=esc_selected[24];
     end
     if(issue_fire) begin
       prefetch_valid<=0;stream_active<=1;active_port<=prefetch_port;
     end
     if(stream_active&&pv&&pr&&pd[288]) stream_active<=0;

     // Mutually exclusive ESC wait buckets make the remaining throughput loss
     // attributable in hardware.  Count only after the pool has initialized.
     if(pi) begin
       if(prefetch_valid) esc_prefetch_full<=esc_prefetch_full+1'b1;
       if(!stream_active&&!prefetch_valid) pool_read_gap_cycles<=pool_read_gap_cycles+1'b1;
       if(!prefetch_valid&&!escv) begin
         if(!any_head) esc_idle_no_head<=esc_idle_no_head+1'b1;
         else if(!any_credit_eligible) esc_idle_credit<=esc_idle_credit+1'b1;
         else if(!any_unpaused) esc_idle_pause<=esc_idle_pause+1'b1;
         else if(!any_tx_space) esc_idle_tx_space<=esc_idle_tx_space+1'b1;
         else esc_idle_policy<=esc_idle_policy+1'b1;
       end
     end
   end
 end
 generate for(g=0;g<2;g=g+1) begin: tx
   wire tv,tr;wire [FW-1:0] td;wire [1:0] txmr;wire [FW-1:0] txmd[0:1];
   assign txmd[0]=pd;assign txmd[1]=rd[g];
   stream_arbiter enqueue(.clk(clk),.rst(rst),.s_valid({rv[g]&&ACK_MODE==1,pv&&stream_active&&active_port==g}),
     .s_ready(txmr),.s_frame(txmd),.m_valid(tv),.m_ready(tr),.m_frame(td));
   assign poolready[g]=txmr[0];
   assign rr[g]=(ACK_MODE==0)?ctrlr[g]:((ACK_MODE==1)?txmr[1]:ajr[g]);
   assign ctrlv[g]=ACK_MODE==0&&rv[g];assign ctrld[g]=rd[g];
   wire [0:0] thv;wire [MW-1:0] thm[0:0];wire tcr;
   packet_bank #(.CELLS(TX_CELLS),.ADMIT(1)) fifo(
     .clk(clk),.rst(rst),.initial_seq(initial_seq),.iv(tv),.ir(tr),.id(td),.iq(1'b0),.hv(thv),.hm(thm),
     .cv(thv[0]),.cr(tcr),.cq(1'b0),.ov(ov[g]),.ready(ready[g]),.od(od[g]),.unused(1'b0),
     .free_cells(txfree[g]),.initialized(txini[g]),.empty(txempty[g]),.fault(txfault[g]));
   assign tx_used[g]=TX_CELLS-txfree[g];
 end endgenerate
 assign initialized=pi&&(&txini);
 assign empty=pe&&!prefetch_valid&&!stream_active&&(&txempty)&&(&ae)&&(&fe);
 assign fault=pf||sf||(|wf)||(|txfault);
 assign fault_detail={txfault,wf,sf,pf};
endmodule
