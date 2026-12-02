`timescale 1ns/1ps
package fabric_pkg;
  parameter DW=256, KW=32, MW=145, FW=DW+KW+1+MW;
  // Exchange header remains Qid16/GTP16/SeqCtx32/Seq16 (low 80 bits).
  // Remaining fields are the virtual transport envelope, not an Ethernet header.
  typedef logic [MW-1:0] meta_t;
  // Internal fabric protocol, NOT the UB or Ethernet wire format.
  // Control occupies a real one-beat 32 B frame in the serializer.
  function automatic integer kind(input meta_t m); kind=m[142:140]; endfunction
  function automatic logic [FW-1:0] control_frame(input integer typ,target,context_id,
      input logic [31:0] cumulative,input logic [15:0] expected,input logic [31:0] stamp);
    meta_t m;logic [255:0] payload;
    begin
      m=make_meta(target,0,target*2,0,32,0,0);m[142:140]=typ;
      payload='0;payload[31:0]=cumulative;payload[47:32]=expected;
      payload[55:48]=context_id;payload[87:56]=stamp;payload[103:88]=16'h0001;
      control_frame={m,1'b1,32'hffffffff,payload};
    end
  endfunction
  function automatic integer plen(input meta_t m); plen=m[95:80]; endfunction
  // Payload storage is allocated in 64-byte cells, while link CBFC follows
  // the scheme-2.2 160-byte accounting unit.  Keep the two ledgers separate.
  function automatic integer cells(input meta_t m); cells=(plen(m)+63)/64; endfunction
  function automatic integer cbfc_cells(input meta_t m); cbfc_cells=(plen(m)+159)/160; endfunction
  function automatic integer beats(input meta_t m); beats=(plen(m)+31)/32; endfunction
  function automatic integer dest(input meta_t m); dest={m[24],m[16]}; endfunction
  function automatic integer cosid(input meta_t m); cosid=m[0]; endfunction
  function automatic integer qid8(input meta_t m); qid8={m[24],m[16],m[0]}; endfunction
  function automatic integer ctx8(input meta_t m); ctx8={m[48],m[16],m[0]}; endfunction
  function automatic integer oqid(input meta_t m); oqid={m[16],m[0]}; endfunction
  function automatic meta_t make_meta(input integer sid,port,d,c,n,id,path);
    meta_t m; logic [15:0] g,q;
    begin
      g=((d/2)<<8)|(d%2); q=(g<<1)|c; m='0;
      m[15:0]=q; m[31:16]=g; m[63:32]=(sid<<16)|q;
      m[95:80]=n; m[127:96]=id; m[135:128]=port; m[144]=path;
      make_meta=m;
    end
  endfunction
  function automatic logic [KW-1:0] keep_mask(input integer n,b);
    integer j; begin
      for(j=0;j<KW;j=j+1) keep_mask[j]=(b*KW+j<n);
    end
  endfunction
  function automatic logic [DW-1:0] pattern(input meta_t m,input integer b);
    integer j; logic [31:0] v; begin
      for(j=0;j<8;j=j+1) begin
        v=32'hA5963CC3 ^ m[127:96] ^ (m[135:128]<<24) ^
          (m[48]<<23) ^ (qid8(m)<<16) ^ (plen(m)<<2) ^ (b*8+j);
        pattern[j*32+:32]=v;
      end
    end
  endfunction
endpackage
