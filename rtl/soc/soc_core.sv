// Everything except the RAM: this is the block taken through synthesis and
// layout. The tightly coupled memory sits outside on two synchronous ports.
//
//   0x8000_0000  64 KiB RAM (instructions and data)
//   0x1000_0000  timer    0x1000_1000  UART    0x1000_2000  GPIO
module soc_core (
    input  logic        clk,
    input  logic        arst_n,
    input  logic        test_mode,     // scan test: clock gate on, reset synchroniser bypassed
    output logic [13:0] ram_i_addr,
    input  logic [31:0] ram_i_rdata,
    output logic        ram_d_en,
    output logic [3:0]  ram_d_wstrb,
    output logic [13:0] ram_d_addr,
    output logic [31:0] ram_d_wdata,
    input  logic [31:0] ram_d_rdata,
    output logic        uart_tx,
    input  logic        uart_rx,
    input  logic [7:0]  gpio_in,
    output logic [7:0]  gpio_out,
    output logic [7:0]  gpio_oe,
    output logic        core_sleep
);
  logic rst_sync_n, rst_n, core_clk;
  reset_sync u_rst (.clk(clk), .arst_n(arst_n), .rst_n(rst_sync_n));
  assign rst_n = test_mode ? arst_n : rst_sync_n;
  clkgate u_cg (.clk(clk), .en(!core_sleep), .te(test_mode), .gclk(core_clk));

  /* verilator lint_off UNUSEDSIGNAL */
  logic [31:0] imem_addr;            // fetches wrap inside the RAM window
  /* verilator lint_on UNUSEDSIGNAL */
  logic        d_req, d_we, d_ack, d_err;
  logic [31:0] d_addr, d_wdata, d_rdata;
  logic [3:0]  d_wstrb;
  logic        irq_timer, irq_uart, irq_gpio;

  /* verilator lint_off PINCONNECTEMPTY */
  rv32_core u_core (
      .clk(core_clk), .rst_n(rst_n), .imem_addr(imem_addr), .imem_rdata(ram_i_rdata),
      .dmem_req(d_req), .dmem_we(d_we), .dmem_addr(d_addr), .dmem_wdata(d_wdata), .dmem_wstrb(d_wstrb),
      .dmem_ack(d_ack), .dmem_err(d_err), .dmem_rdata(d_rdata),
      .irq_timer(irq_timer), .irq_ext(irq_uart || irq_gpio), .sleeping(core_sleep),
      .rvfi_valid(), .rvfi_pc(), .rvfi_instr(), .rvfi_rd(), .rvfi_rd_wdata(), .rvfi_trap(), .rvfi_intr());
  /* verilator lint_on PINCONNECTEMPTY */

  assign ram_i_addr = imem_addr[15:2];

  // --- data-side decode
  logic sel_ram, sel_per, ram_rvalid;
  assign sel_ram = (d_addr[31:16] == 16'h8000);
  assign sel_per = (d_addr[31:16] == 16'h1000);

  assign ram_d_en    = d_req && sel_ram && !ram_rvalid;
  assign ram_d_wstrb = d_we ? d_wstrb : 4'b0;
  assign ram_d_addr  = d_addr[15:2];
  assign ram_d_wdata = d_wdata;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) ram_rvalid <= 1'b0;
    else        ram_rvalid <= ram_d_en && !d_we;
  end

  logic        per_ack, per_err;
  logic [31:0] per_rdata;
  always_comb begin
    if (sel_ram)      begin d_ack = d_we || ram_rvalid; d_err = 1'b0;    d_rdata = ram_d_rdata; end
    else if (sel_per) begin d_ack = per_ack;            d_err = per_err; d_rdata = per_rdata;   end
    else              begin d_ack = d_req;              d_err = 1'b1;    d_rdata = 32'b0;       end
  end

  // --- AXI4-Lite to the peripherals
  logic        awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [31:0] awaddr, araddr;
  /* verilator lint_on UNUSEDSIGNAL */
  logic [31:0] wdata, rdata;
  logic [3:0]  wstrb;
  logic [1:0]  bresp, rresp;

  axil_master u_axi (
      .clk(clk), .rst_n(rst_n), .req(d_req && sel_per), .we(d_we), .addr(d_addr), .wdata(d_wdata),
      .wstrb(d_wstrb), .ack(per_ack), .err(per_err), .rdata(per_rdata),
      .awvalid, .awready, .awaddr, .wvalid, .wready, .wdata_o(wdata), .wstrb_o(wstrb),
      .bvalid, .bready, .bresp, .arvalid, .arready, .araddr, .rvalid, .rready, .rdata_i(rdata), .rresp);

  periph_subsys u_periph (
      .clk, .rst_n, .awvalid, .awready, .awaddr(awaddr[15:0]), .wvalid, .wready, .wdata, .wstrb,
      .bvalid, .bready, .bresp, .arvalid, .arready, .araddr(araddr[15:0]), .rvalid, .rready, .rdata, .rresp,
      .irq_timer, .irq_uart, .irq_gpio, .uart_tx, .uart_rx, .gpio_in, .gpio_out, .gpio_oe);
endmodule
