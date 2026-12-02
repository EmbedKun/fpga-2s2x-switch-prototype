`timescale 1ns/1ps
module s_ingress # (parameter SID=0,QMU_CELLS=256,SPRAY_QUANTUM=1024,SPRAY_SEED=0,X_CREDIT=2016)(
  input wire clk,rst,input wire [15:0] initial_seq,input wire [2:0] spray_mode,
  input wire [1:0] iv,output wire [1:0] ir,input wire [fabric_pkg::FW-1:0] id[0:1],
  output wire [1:0] ov,input wire [1:0] ready,output wire [fabric_pkg::FW-1:0] od[0:1],
  input wire [1:0] ackv,input wire [fabric_pkg::FW-1:0] ackd[0:1],
  output wire [31:0] credit[0:1],credit_stalls[0:1],qmu_used[0:1],qmu_highwater[0:1],consumed[0:1],restored[0:1],
  output wire [31:0] credit_rtt_last[0:1],credit_rtt_max[0:1],credit_rtt_samples[0:1],
  output wire initialized,empty,fault,output wire [4:0] fault_detail,
  output wire [11:0] qmu_fault_reason,
  output wire [1:0] seq_fire,output wire [2:0] seq_context[0:1],output wire [15:0] seq_value[0:1]
);
  import fabric_pkg::*;
  wire [1:0] hv,cv,cr,dv,dr,ini,emp,pf,sf,idle;
  wire [5:0] pfr[0:1];
  wire [MW-1:0] hm[0:1];wire [FW-1:0] dd[0:1];
  wire [1:0] cmds[0:1],drs[0:1];
  wire [1:0] spray_req,spray_grant;
  wire spray_path,spray_fault;
  wire [MW-1:0] spray_meta[0:1];
  reg [1:0] path_assigned;
  reg [1:0] assigned_path;
  wire [1:0] sender_hv;
  wire [MW-1:0] sender_hm[0:1];
  spray_selector #(.SID(SID),.QUANTUM(SPRAY_QUANTUM),.SEED(SPRAY_SEED)) spray(
    .clk(clk),.rst(rst),.mode(spray_mode),.request(spray_req),.meta(spray_meta),
    .grant(spray_grant),.path(spray_path),.fault(spray_fault));
  reg [15:0] seq_next[0:7];
  assign seq_value[0]=seq_next[seq_context[0]];
  assign seq_value[1]=seq_next[seq_context[1]]+(seq_fire[0]&&seq_context[0]==seq_context[1]);
  integer k;
  always @(posedge clk) begin
    if(rst) for(k=0;k<8;k=k+1) seq_next[k]<=initial_seq;
    else for(k=0;k<8;k=k+1) seq_next[k]<=seq_next[k]+(seq_fire[0]&&seq_context[0]==k)+(seq_fire[1]&&seq_context[1]==k);
  end
  assign initialized=&ini;assign empty=(&emp)&&(&idle)&&!(|spray_req)&&!(|path_assigned);assign fault=(|pf)||(|sf)||spray_fault;
  assign fault_detail={spray_fault,sf,pf};
  always @(posedge clk) begin
    if(rst) begin path_assigned<=0;assigned_path<=0;end
    else begin
      for(integer a=0;a<2;a=a+1) begin
        if(spray_grant[a]) begin path_assigned[a]<=1;assigned_path[a]<=spray_path;end
        if((cmds[0][a]||cmds[1][a])&&cr[a]) path_assigned[a]<=0;
      end
    end
  end
  genvar g;
  generate for(g=0;g<2;g=g+1) begin: lineq
    wire [0:0] hv1;wire [MW-1:0] hm1[0:0];
    wire fifo_ready;
    wire [31:0] freecells;
    assign qmu_used[g]=QMU_CELLS-freecells;
    assign qmu_fault_reason[g*6+:6]=pfr[g];
    // A packet is first committed to QMU.  Only a complete queue head is
    // presented to the source-side DRR, which then binds that head to X0/X1
    // until the corresponding CBFC sender accepts the dequeue command.
    assign spray_req[g]=hv[g]&&!path_assigned[g];
    assign spray_meta[g]=hm[g];
    assign sender_hv[g]=hv[g]&&path_assigned[g];
    assign sender_hm[g]={assigned_path[g],hm[g][MW-2:0]};
    assign ir[g]=fifo_ready;
    assign cv[g]=cmds[0][g]||cmds[1][g];assign dr[g]=drs[0][g]||drs[1][g];
    assign hv[g]=hv1[0];assign hm[g]=hm1[0];
    packet_bank #(.CELLS(QMU_CELLS),.ADMIT(1)) fifo(
      .clk(clk),.rst(rst),.initial_seq(initial_seq),.iv(iv[g]),.ir(fifo_ready),.id(id[g]),.iq(1'b0),
      .hv(hv1),.hm(hm1),.cv(cv[g]),.cr(cr[g]),.cq(1'b0),.ov(dv[g]),.ready(dr[g]),.unused(1'b0),.od(dd[g]),
      .initialized(ini[g]),.empty(emp[g]),.fault(pf[g]),.fault_reason(pfr[g]),
      .free_cells(freecells),.highwater(qmu_highwater[g]));
    credit_sender #(.PATH(g),.INITIAL(X_CREDIT)) sender(
      .clk(clk),.rst(rst),.initial_seq(initial_seq),.head_valid(sender_hv),.head_meta(sender_hm),.cmd_valid(cmds[g]),.cmd_ready(cr),
      .data_valid(dv),.data_ready(drs[g]),.data_frame(dd),.ack_valid(ackv[g]),.ack_frame(ackd[g]),
      .seq_fire(seq_fire[g]),.seq_context(seq_context[g]),.seq_value(seq_value[g]),
      .m_valid(ov[g]),.m_ready(ready[g]),.m_frame(od[g]),.idle(idle[g]),.fault(sf[g]),
      .credit(credit[g]),.credit_stalls(credit_stalls[g]),.consumed(consumed[g]),.restored(restored[g]),
      .rtt_last(credit_rtt_last[g]),.rtt_max(credit_rtt_max[g]),.rtt_samples(credit_rtt_samples[g]));
  end endgenerate
endmodule
