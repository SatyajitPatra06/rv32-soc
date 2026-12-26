// APB4 protocol rules, bound to the AXI4-Lite to APB bridge.
module apb_sva (
    input logic        clk, rst_n,
    input logic [2:0]  psel, pready,
    input logic        penable, pwrite,
    input logic [11:0] paddr,
    input logic [31:0] pwdata,
    input logic [3:0]  pstrb
);
  default clocking cb @(posedge clk); endclocking
  default disable iff (!rst_n);
  logic sel, rdy;
  assign sel = |psel;
  assign rdy = |(psel & pready);

  a_onehot:  assert property ($onehot0(psel));
  a_setup:   assert property (sel && !penable |=> sel && penable);
  a_enable:  assert property (penable |-> sel);
  a_first:   assert property ($rose(sel) |-> !penable);
  a_stable:  assert property (sel && !(penable && rdy) |=> $stable({psel, pwrite, paddr, pwdata, pstrb}));
  a_done:    assert property (penable && rdy |=> !penable);
  a_rstrb:   assert property (sel && !pwrite |-> pstrb == 4'b0);
endmodule
