`timescale 1ns/1ps
// Shared 64-byte cells, linked packets and linked descriptor queues.
// A descriptor is the packet's first cell: no separate fixed packet-slot quota.
// REORDER uses sequence-indexed descriptor slots but the SAME globally shared payload pool.
module cell_store #(
  parameter CELLS=4096,QUEUES=16,REORDER=0,WINDOW=256,
  parameter CW=$clog2(CELLS),QW=(QUEUES<2?1:$clog2(QUEUES))
)(
  input wire clk,rst,input wire [15:0] initial_seq,
  input wire s_valid,output wire s_ready,input wire [255:0] s_data,
  input wire [31:0] s_keep,input wire s_last,input fabric_pkg::meta_t s_meta,
  input wire [QW-1:0] s_queue,
  output wire [QUEUES-1:0] head_valid,
  output wire [fabric_pkg::MW-1:0] head_meta[0:QUEUES-1],
  input wire cmd_valid,output wire cmd_ready,input wire [QW-1:0] cmd_queue,
  output wire m_valid,input wire m_ready,output wire [255:0] m_data,
  output wire [31:0] m_keep,output wire m_last,output fabric_pkg::meta_t m_meta,
  output wire initialized,empty,read_idle,output wire [CW:0] free_count_out,
  output reg [31:0] used_by_queue[0:QUEUES-1],
  output wire [15:0] expected_out[0:QUEUES-1],
  output wire release_cell,release_packet,output fabric_pkg::meta_t release_meta,
  output reg [31:0] accepted,released,highwater,output reg fault,
  output reg [5:0] fault_reason,
  // Aggregate strict-reorder diagnostics.  A hole means at least one later
  // packet is complete for a context while its expected sequence is absent.
  output reg [31:0] reorder_hole_cycles,reorder_hole_events,reorder_hole_max_age
);
  import fabric_pkg::*;
  (* ram_style="block" *) reg [255:0] ram[0:CELLS*2-1];
  (* ram_style="distributed" *) reg [CW-1:0] next_cell[0:CELLS-1],next_packet[0:CELLS-1];
  (* ram_style="block" *) reg [MW-1:0] metas[0:CELLS-1];
  reg [MW-1:0] meta_read;
  reg [CW-1:0] free_ids[0:CELLS-1];
  reg [CW-1:0] fr,fw,init_id; reg [CW:0] free_count;
  reg init_done,writing,new_cell;
  reg [CW-1:0] whead,wcell;reg [QW-1:0] wq;reg [15:0] wbeat;reg [MW-1:0] wm;
  reg [CW-1:0] qhead[0:QUEUES-1],qtail[0:QUEUES-1];
  reg [MW-1:0] cached_head[0:QUEUES-1];
  reg [QUEUES-1:0] cached_valid;
  reg [CW-1:0] cached_id[0:QUEUES-1];
  // One pipelined descriptor lookup, not QUEUES parallel asynchronous
  // pointer -> metadata -> arbiter -> pointer -> metadata read chains.
  reg [QW-1:0] scan_q,lookup_q,fill_q,next_meta_q;
  reg lookup_valid,fill_valid,next_meta_pending,fifo_fill_pending;
  reg [QW-1:0] fifo_fill_q;
  reg [15:0] lookup_seq,fill_seq;
  reg [CW-1:0] lookup_id,fill_id,next_meta_id;
  wire [MW-1:0] fill_meta=meta_read;
  reg [CW:0] qcount[0:QUEUES-1];
  reg [CW-1:0] reorder_head[0:QUEUES*WINDOW-1];
  reg [QUEUES*WINDOW-1:0] complete;
  reg [CW:0] complete_count[0:QUEUES-1];
  reg [15:0] expected[0:QUEUES-1];
  reg any_reorder_hole,hole_active_d;
  reg [31:0] hole_age;
  reg busy,fetching,ov,ol,ohalf;
  reg [CW-1:0] fcell,ocell;
  reg fhalf;reg [15:0] fbeat;reg [QW-1:0] rq;
  reg [MW-1:0] rm;reg [255:0] od;reg [31:0] ok;
  wire infire=s_valid&&s_ready;
  wire alloc=infire&&(!writing||new_cell);
  wire [CW-1:0] incell=(!writing||new_cell)?free_ids[fr]:wcell;
  wire [QW-1:0] inq=writing?wq:s_queue;
  wire [15:0] inbeat=writing?wbeat:16'b0;
  wire commit=infire&&s_last;
  wire take=cmd_valid&&cmd_ready;
  wire [CW-1:0] selected_head;
  wire [CW-1:0] following=next_packet[qhead[cmd_queue]];
  assign selected_head=REORDER ? cached_id[cmd_queue] : qhead[cmd_queue];
  assign initialized=init_done;assign free_count_out=free_count;
  assign read_idle=init_done&&!busy;
  assign s_ready=init_done && ((writing&&!new_cell)||free_count!=0);
  assign cmd_ready=init_done&&!busy&&head_valid[cmd_queue];
  assign m_valid=ov;assign m_data=od;assign m_keep=ok;assign m_last=ol;assign m_meta=rm;
  assign release_cell=ov&&m_ready&&(ohalf||ol);
  assign release_packet=ov&&m_ready&&ol;assign release_meta=rm;
  assign empty=init_done&&free_count==CELLS&&!writing&&!busy;
  genvar g;
  generate for(g=0;g<QUEUES;g=g+1) begin: heads
    assign head_valid[g]=cached_valid[g] && (REORDER ? 1'b1 : qcount[g]!=0);
    assign head_meta[g]=cached_head[g];
    assign expected_out[g]=expected[g];
  end endgenerate
  integer j;integer ri;
  always @* begin
    any_reorder_hole=0;
    if(REORDER) begin
      for(integer hq=0;hq<QUEUES;hq=hq+1)
        if(complete_count[hq]!=0 &&
           !complete[hq*WINDOW+(expected[hq]%WINDOW)])
          any_reorder_hole=1;
    end
  end
  always @(posedge clk) begin
    if(infire) ram[incell*2+inbeat[0]]<=s_data;
    if(alloc && writing) next_cell[wcell]<=incell;
    if(infire&&!writing) metas[incell]<=s_meta;
    // One synchronous metadata read port shared by all queue heads.
    // No reset on the RAM output; validity is carried in the lookup pipeline.
    meta_read<=metas[REORDER?lookup_id:next_meta_id];
    if(commit&&!REORDER&&qcount[inq]!=0) next_packet[qtail[inq]]<=writing?whead:incell;
    if(commit&&REORDER) reorder_head[inq*WINDOW+(s_meta[79:64]%WINDOW)]<=writing?whead:incell;
    if(!init_done) free_ids[init_id]<=init_id;
    else if(release_cell) free_ids[fw]<=ocell;
    // Elastic output register: one synchronous RAM word per cycle when unstalled.
    if(fetching&&(!ov||m_ready)) od<=ram[fcell*2+fhalf];
  end
  always @(posedge clk) begin
    if(rst) begin
      init_done<=0;init_id<=0;fr<=0;fw<=0;free_count<=0;
      writing<=0;new_cell<=0;whead<=0;wcell<=0;wq<=0;wbeat<=0;wm<=0;
      busy<=0;fetching<=0;ov<=0;ol<=0;ohalf<=0;fcell<=0;ocell<=0;fhalf<=0;fbeat<=0;rq<=0;rm<=0;ok<=0;
      complete<=0;accepted<=0;released<=0;highwater<=0;fault<=0;fault_reason<=0;
      reorder_hole_cycles<=0;reorder_hole_events<=0;reorder_hole_max_age<=0;
      hole_active_d<=0;hole_age<=0;
      cached_valid<=0;scan_q<=0;lookup_valid<=0;fill_valid<=0;next_meta_pending<=0;fifo_fill_pending<=0;fifo_fill_q<=0;
      lookup_q<=0;fill_q<=0;lookup_seq<=0;fill_seq<=0;lookup_id<=0;fill_id<=0;
      next_meta_q<=0;next_meta_id<=0;
      for(j=0;j<QUEUES;j=j+1) begin
        qhead[j]<=0;qtail[j]<=0;qcount[j]<=0;complete_count[j]<=0;
        cached_head[j]<=0;cached_id[j]<=0;used_by_queue[j]<=0;expected[j]<=initial_seq;
      end
    end else if(!init_done) begin
      if(init_id==CELLS-1) begin init_done<=1;free_count<=CELLS;end
      else init_id<=init_id+1'b1;
    end else begin
      hole_active_d<=any_reorder_hole;
      if(any_reorder_hole) begin
        reorder_hole_cycles<=reorder_hole_cycles+1'b1;
        if(!hole_active_d) reorder_hole_events<=reorder_hole_events+1'b1;
        hole_age<=hole_age+1'b1;
        if(hole_age+1'b1>reorder_hole_max_age)
          reorder_hole_max_age<=hole_age+1'b1;
      end else hole_age<=0;
      if(REORDER) begin
        scan_q<=scan_q==QUEUES-1?0:scan_q+1'b1;
        lookup_valid<=!cached_valid[scan_q] && complete[scan_q*WINDOW+(expected[scan_q]%WINDOW)] && !(busy&&rq==scan_q);
        lookup_q<=scan_q;lookup_seq<=expected[scan_q];
        lookup_id<=reorder_head[scan_q*WINDOW+(expected[scan_q]%WINDOW)];
        fill_valid<=lookup_valid;fill_q<=lookup_q;fill_seq<=lookup_seq;fill_id<=lookup_id;
        // Reject stale lookups when the context advanced or is being read.
        if(fill_valid && expected[fill_q]==fill_seq &&
           !(busy&&rq==fill_q) && !(take&&cmd_queue==fill_q)) begin
          cached_head[fill_q]<=fill_meta;cached_id[fill_q]<=fill_id;cached_valid[fill_q]<=1;
          if(fill_meta[79:64]!=fill_seq) begin fault<=1;fault_reason[4]<=1;end
        end
      end else begin
        next_meta_pending<=0;
        fifo_fill_pending<=next_meta_pending;fifo_fill_q<=next_meta_q;
        if(fifo_fill_pending) begin
          cached_head[fifo_fill_q]<=meta_read;cached_valid[fifo_fill_q]<=1;
        end
      end
      if(CELLS-free_count>highwater) highwater<=CELLS-free_count;
      case({alloc,release_cell}) 2'b10:free_count<=free_count-1'b1;2'b01:free_count<=free_count+1'b1;default:;endcase
      if(alloc) begin
        // Do not rely on natural binary rollover: the documented 48 KiB
        // QMU is 768 64-byte cells, which is intentionally not a power of 2.
        fr<=(fr==CELLS-1)?0:fr+1'b1;wcell<=incell;
        if(!writing) begin whead<=incell;wq<=s_queue;wm<=s_meta;end
      end
      if(release_cell) fw<=(fw==CELLS-1)?0:fw+1'b1;
      for(j=0;j<QUEUES;j=j+1) begin
        case({alloc&&inq==j,release_cell&&rq==j})
          2'b10:used_by_queue[j]<=used_by_queue[j]+1'b1;
          2'b01:used_by_queue[j]<=used_by_queue[j]-1'b1;
          default:;
        endcase
        if(!REORDER) begin
          case({commit&&inq==j,take&&cmd_queue==j})
            2'b10:qcount[j]<=qcount[j]+1'b1;
            2'b01:qcount[j]<=qcount[j]-1'b1;
            default:;
          endcase
          if(take&&cmd_queue==j) begin
            cached_valid[j]<=0;
            if(qcount[j]>1) begin
              qhead[j]<=following;next_meta_pending<=1;next_meta_q<=cmd_queue;next_meta_id<=following;
            end
          end
          if(commit&&inq==j) begin
            qtail[j]<=writing?whead:incell;
            if(qcount[j]==0||(qcount[j]==1&&take&&cmd_queue==j)) begin
              qhead[j]<=writing?whead:incell;cached_head[j]<=s_meta;cached_valid[j]<=1;
            end
          end
        end else begin
          case({commit&&inq==j,release_packet&&rq==j})
            2'b10:complete_count[j]<=complete_count[j]+1'b1;
            2'b01:complete_count[j]<=complete_count[j]-1'b1;
            default:;
          endcase
        end
      end
      if(infire) begin
        if(plen(s_meta)<1) begin fault<=1;fault_reason[0]<=1;end
        if(s_keep!=keep_mask(plen(s_meta),inbeat)) begin fault<=1;fault_reason[1]<=1;end
        if(s_last!=(inbeat==beats(s_meta)-1)) begin fault<=1;fault_reason[2]<=1;end
        if(writing&&(s_meta!=wm||s_queue!=wq)) begin fault<=1;fault_reason[3]<=1;end
        if(s_last) begin
          writing<=0;new_cell<=0;wbeat<=0;accepted<=accepted+1'b1;
          if(REORDER) begin
            ri=inq*WINDOW+(s_meta[79:64]%WINDOW);
            if(complete[ri] || ((s_meta[79:64]-expected[inq])&16'hffff)>=WINDOW) begin
              fault<=1;fault_reason[4]<=1;
            end
            complete[ri]<=1;
          end
        end else begin writing<=1;wbeat<=inbeat+1'b1;new_cell<=inbeat[0];end
      end
      if(take) begin
        busy<=1;fetching<=1;fcell<=selected_head;fhalf<=0;fbeat<=0;rq<=cmd_queue;
        rm<=cached_head[cmd_queue];
        if(REORDER) cached_valid[cmd_queue]<=0;
      end
      if(ov&&m_ready) ov<=0;
      if(fetching&&(!ov||m_ready)) begin
        ov<=1;ocell<=fcell;ohalf<=fhalf;ol<=fbeat==beats(rm)-1;ok<=keep_mask(plen(rm),fbeat);
        if(fbeat==beats(rm)-1) fetching<=0;
        else begin
          fbeat<=fbeat+1'b1;fhalf<=~fhalf;
          if(fhalf) fcell<=next_cell[fcell];
        end
      end
      if(release_packet) begin
        busy<=0;released<=released+1'b1;
        if(REORDER) begin complete[rq*WINDOW+(expected[rq]%WINDOW)]<=0;expected[rq]<=expected[rq]+1'b1;end
      end
      if(release_cell&&(free_count==CELLS||used_by_queue[rq]==0)) begin
        fault<=1;fault_reason[5]<=1;
      end
    end
  end
`ifndef SYNTHESIS
  // Verification-only allocation bitmap is independent of the DUT free list.
  reg [CELLS-1:0] owned;integer total_owned;
  reg held_valid;reg [FW-1:0] held_frame;
  always @(posedge clk) begin
    if(rst||!init_done) begin owned<=0;held_valid<=0;end
    else begin
      total_owned=0;for(integer a=0;a<QUEUES;a=a+1) total_owned=total_owned+used_by_queue[a];
      if(free_count+total_owned!=CELLS) $fatal(1,"cell ledger conservation %m");
      if(alloc) begin
        if(owned[incell]) $fatal(1,"double allocation %m cell=%0d",incell);
        owned[incell]<=1;
      end
      if(release_cell) begin
        if(!owned[ocell]) $fatal(1,"unowned free %m cell=%0d",ocell);
        owned[ocell]<=0;
      end
      if(held_valid&&(!m_valid||{m_meta,m_last,m_keep,m_data}!==held_frame)) $fatal(1,"stream stability %m");
      held_valid<=m_valid&&!m_ready;held_frame<={m_meta,m_last,m_keep,m_data};
    end
  end
  initial begin
    if(CELLS<2) $fatal(1,"CELLS must be >=2");
    if(REORDER&&(WINDOW<2||(WINDOW&(WINDOW-1))!=0||WINDOW>=32768)) $fatal(1,"invalid reorder WINDOW");
  end
`endif
endmodule
