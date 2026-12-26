// Dual-clock FIFO with Gray-coded pointers (library block, not used by the
// SoC, which has a single clock). Only one bit of a Gray pointer changes per
// step, so a pointer sampled mid-change is either the old or the new value,
// never a mixture. `wfull` and `rempty` are pessimistic but always safe.
module async_fifo #(
    parameter int WIDTH = 8,
    parameter int AW    = 3
) (
    input  logic             wclk,
    input  logic             wrst_n,
    input  logic             winc,
    input  logic [WIDTH-1:0] wdata,
    output logic             wfull,
    input  logic             rclk,
    input  logic             rrst_n,
    input  logic             rinc,
    output logic [WIDTH-1:0] rdata,
    output logic             rempty
);
  logic [WIDTH-1:0] mem [0:(1<<AW)-1];
  logic [AW:0] wbin, wgray, wbin_n, wgray_n, rbin, rgray, rbin_n, rgray_n;
  logic [AW:0] wq1, wq2, rq1, rq2;   // two-flop synchronisers

  assign wbin_n  = wbin + {{AW{1'b0}}, winc && !wfull};
  assign wgray_n = (wbin_n >> 1) ^ wbin_n;
  assign rbin_n  = rbin + {{AW{1'b0}}, rinc && !rempty};
  assign rgray_n = (rbin_n >> 1) ^ rbin_n;
  assign rdata   = mem[rbin[AW-1:0]];

  always_ff @(posedge wclk) if (winc && !wfull) mem[wbin[AW-1:0]] <= wdata;

  always_ff @(posedge wclk or negedge wrst_n) begin
    if (!wrst_n) begin
      wbin <= '0; wgray <= '0; wq1 <= '0; wq2 <= '0; wfull <= 1'b0;
    end else begin
      wbin <= wbin_n; wgray <= wgray_n;
      wq1  <= rgray;  wq2 <= wq1;
      // full: write pointer is exactly one lap ahead, i.e. top two Gray bits differ
      wfull <= (wgray_n == {~wq2[AW:AW-1], wq2[AW-2:0]});
    end
  end
  always_ff @(posedge rclk or negedge rrst_n) begin
    if (!rrst_n) begin
      rbin <= '0; rgray <= '0; rq1 <= '0; rq2 <= '0; rempty <= 1'b1;
    end else begin
      rbin <= rbin_n; rgray <= rgray_n;
      rq1  <= wgray;  rq2 <= rq1;
      rempty <= (rgray_n == rq2);
    end
  end
endmodule
