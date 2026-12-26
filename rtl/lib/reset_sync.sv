// Reset asserts asynchronously and releases synchronously to clk, which
// avoids recovery/removal violations on every flop in the domain.
module reset_sync (
    input  logic clk,
    input  logic arst_n,
    output logic rst_n
);
  logic meta;
  always_ff @(posedge clk or negedge arst_n) begin
    if (!arst_n) {rst_n, meta} <= 2'b00;
    else         {rst_n, meta} <= {meta, 1'b1};
  end
endmodule
