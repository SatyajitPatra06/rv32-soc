// Integrated clock gate. The latch is transparent while clk is low, so `en`
// may change at any time during the low phase without producing a glitch.
module clkgate (
    input  logic clk,
    input  logic en,
    output logic gclk
);
`ifdef SKY130
  sky130_fd_sc_hd__dlclkp_1 u_icg (.CLK(clk), .GATE(en), .GCLK(gclk));
`elsif FPGA
  // FPGAs should not gate clocks in fabric. Sleep is still correct because
  // the pipeline freezes itself while WFI waits.
  logic unused;
  assign unused = en;
  assign gclk   = clk;
`else
  logic en_latched;
  /* verilator lint_off COMBDLY */
  /* verilator lint_off LATCH */
  always_latch if (!clk) en_latched <= en;
  /* verilator lint_on LATCH */
  /* verilator lint_on COMBDLY */
  assign gclk = clk & en_latched;
`endif
endmodule
