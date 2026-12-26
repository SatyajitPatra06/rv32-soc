// 64 KiB dual-port synchronous RAM (port I read only, port D read/write).
// Written so that FPGA tools infer block RAM.
module tcm_ram #(
    parameter INIT_FILE = ""
) (
    input  logic        clk,
    input  logic [13:0] i_addr,
    output logic [31:0] i_rdata,
    input  logic        d_en,
    input  logic [3:0]  d_wstrb,
    input  logic [13:0] d_addr,
    input  logic [31:0] d_wdata,
    output logic [31:0] d_rdata
);
  logic [31:0] mem [0:16383];
  initial if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
  always_ff @(posedge clk) i_rdata <= mem[i_addr];
  always_ff @(posedge clk) if (d_en) begin
    if (d_wstrb[0]) mem[d_addr][7:0]   <= d_wdata[7:0];
    if (d_wstrb[1]) mem[d_addr][15:8]  <= d_wdata[15:8];
    if (d_wstrb[2]) mem[d_addr][23:16] <= d_wdata[23:16];
    if (d_wstrb[3]) mem[d_addr][31:24] <= d_wdata[31:24];
    d_rdata <= mem[d_addr];
  end
endmodule
