// Turns one core data request into one AXI4-Lite transaction.
// All VALID outputs are registered and never depend on READY.
module axil_master (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        req,
    input  logic        we,
    input  logic [31:0] addr,
    input  logic [31:0] wdata,
    input  logic [3:0]  wstrb,
    output logic        ack,
    output logic        err,
    output logic [31:0] rdata,
    output logic        awvalid,
    input  logic        awready,
    output logic [31:0] awaddr,
    output logic        wvalid,
    input  logic        wready,
    output logic [31:0] wdata_o,
    output logic [3:0]  wstrb_o,
    input  logic        bvalid,
    output logic        bready,
    input  logic [1:0]  bresp,
    output logic        arvalid,
    input  logic        arready,
    output logic [31:0] araddr,
    input  logic        rvalid,
    output logic        rready,
    input  logic [31:0] rdata_i,
    input  logic [1:0]  rresp
);
  logic busy;
  assign bready = 1'b1;
  assign rready = 1'b1;
  assign ack    = busy && (bvalid || rvalid);
  assign err    = bvalid ? (bresp != 2'b00) : (rresp != 2'b00);
  assign rdata  = rdata_i;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      busy <= 1'b0; awvalid <= 1'b0; wvalid <= 1'b0; arvalid <= 1'b0;
      awaddr <= '0; araddr <= '0; wdata_o <= '0; wstrb_o <= '0;
    end else begin
      if (awvalid && awready) awvalid <= 1'b0;
      if (wvalid && wready)   wvalid  <= 1'b0;
      if (arvalid && arready) arvalid <= 1'b0;
      if (ack) busy <= 1'b0;
      if (req && !busy) begin
        busy    <= 1'b1;
        awvalid <= we; wvalid <= we; arvalid <= !we;
        if (we) begin awaddr <= addr; wdata_o <= wdata; wstrb_o <= wstrb; end
        else    araddr <= addr;
      end
    end
  end
endmodule
