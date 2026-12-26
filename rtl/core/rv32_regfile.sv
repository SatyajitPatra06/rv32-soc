// 31 x 32-bit register file (x0 is hard-wired to zero), 2 read / 1 write.
// A read of the register being written returns the new value, which covers
// the WB -> ID distance so the forwarding unit only has to handle EX.
module rv32_regfile (
    input  logic        clk,
    input  logic        we,
    input  logic [4:0]  waddr,
    input  logic [31:0] wdata,
    input  logic [4:0]  raddr1,
    output logic [31:0] rdata1,
    input  logic [4:0]  raddr2,
    output logic [31:0] rdata2
);
  logic [31:0] regs [1:31];

  // No reset: software must not read a register before writing it, and
  // leaving the reset out saves an AND gate on each of the 992 flops.
  always_ff @(posedge clk) begin
    if (we && waddr != 5'd0) regs[waddr] <= wdata;
  end

  always_comb begin
    if (raddr1 == 5'd0)                rdata1 = 32'b0;
    else if (we && waddr == raddr1)    rdata1 = wdata;
    else                               rdata1 = regs[raddr1];

    if (raddr2 == 5'd0)                rdata2 = 32'b0;
    else if (we && waddr == raddr2)    rdata2 = wdata;
    else                               rdata2 = regs[raddr2];
  end
endmodule
