`timescale 1ns/1ps
module stream_arbiter(
  input wire clk,rst,input wire [1:0] s_valid,output reg [1:0] s_ready,
  input wire [fabric_pkg::FW-1:0] s_frame[0:1],
  output wire m_valid,input wire m_ready,output wire [fabric_pkg::FW-1:0] m_frame,
  output wire source
);
  reg locked,owner,rr;wire choice=locked?owner:(s_valid[rr]?rr:!rr);
  assign source=choice;assign m_valid=s_valid[choice];assign m_frame=s_frame[choice];
  always @* begin s_ready=0;s_ready[choice]=m_ready;end
  always @(posedge clk) begin
    if(rst) begin locked<=0;owner<=0;rr<=0;end
    else begin
      if(!locked&&m_valid) begin locked<=1;owner<=choice;end
      if(m_valid&&m_ready&&m_frame[288]) begin locked<=0;rr<=!choice;end
    end
  end
endmodule
