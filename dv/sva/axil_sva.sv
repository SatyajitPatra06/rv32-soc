// AXI4-Lite protocol rules, bound to the peripheral subsystem in every simulation.
module axil_sva (
    input logic        clk, rst_n,
    input logic        awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready,
    input logic [15:0] awaddr, araddr,
    input logic [31:0] wdata, rdata,
    input logic [3:0]  wstrb,
    input logic [1:0]  bresp, rresp
);
  default clocking cb @(posedge clk); endclocking
  default disable iff (!rst_n);

  // once VALID is high it stays high, with a stable payload, until READY
  a_aw_hold: assert property (awvalid && !awready |=> awvalid && $stable(awaddr));
  a_w_hold:  assert property (wvalid && !wready |=> wvalid && $stable(wdata) && $stable(wstrb));
  a_ar_hold: assert property (arvalid && !arready |=> arvalid && $stable(araddr));
  a_b_hold:  assert property (bvalid && !bready |=> bvalid && $stable(bresp));
  a_r_hold:  assert property (rvalid && !rready |=> rvalid && $stable(rdata) && $stable(rresp));
  a_no_exokay_b: assert property (bvalid |-> bresp != 2'b01);
  a_no_exokay_r: assert property (rvalid |-> rresp != 2'b01);

  // a response needs an accepted request
  int aw_n, w_n, ar_n;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin aw_n <= 0; w_n <= 0; ar_n <= 0; end
    else begin
      aw_n <= aw_n + int'(awvalid && awready) - int'(bvalid && bready);
      w_n  <= w_n + int'(wvalid && wready) - int'(bvalid && bready);
      ar_n <= ar_n + int'(arvalid && arready) - int'(rvalid && rready);
    end
  end
  a_b_needs_aw_w: assert property (bvalid |-> aw_n > 0 && w_n > 0);
  a_r_needs_ar:   assert property (rvalid |-> ar_n > 0);

  // liveness, bounded: an accepted read is answered within 64 clocks
  int r_wait;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) r_wait <= 0; else r_wait <= (ar_n > 0 && !rvalid) ? r_wait + 1 : 0;
  a_r_bounded: assert property (r_wait < 64);
endmodule
