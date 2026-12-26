// AXI4-Lite peripheral subsystem: bridge + timer (0x0000), UART (0x1000), GPIO (0x2000).
// This is the DUT of the UVM environment.
module periph_subsys (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        awvalid,
    output logic        awready,
    input  logic [15:0] awaddr,
    input  logic        wvalid,
    output logic        wready,
    input  logic [31:0] wdata,
    input  logic [3:0]  wstrb,
    output logic        bvalid,
    input  logic        bready,
    output logic [1:0]  bresp,
    input  logic        arvalid,
    output logic        arready,
    input  logic [15:0] araddr,
    output logic        rvalid,
    input  logic        rready,
    output logic [31:0] rdata,
    output logic [1:0]  rresp,
    output logic        irq_timer,
    output logic        irq_uart,
    output logic        irq_gpio,
    output logic        uart_tx,
    input  logic        uart_rx,
    input  logic [7:0]  gpio_in,
    output logic [7:0]  gpio_out,
    output logic [7:0]  gpio_oe
);
  logic [2:0]  psel, pready, pslverr;
  logic        penable, pwrite;
  logic [11:0] paddr;
  logic [31:0] pwdata;
  logic [3:0]  pstrb;
  logic [95:0] prdata;

  axil_to_apb #(.N_SLAVES(3)) u_bridge (.*);

  apb_timer u_timer (.pclk(clk), .presetn(rst_n), .psel(psel[0]), .penable, .pwrite, .paddr, .pwdata, .pstrb,
      .pready(pready[0]), .pslverr(pslverr[0]), .prdata(prdata[31:0]), .irq(irq_timer));
  apb_uart u_uart (.pclk(clk), .presetn(rst_n), .psel(psel[1]), .penable, .pwrite, .paddr, .pwdata, .pstrb,
      .pready(pready[1]), .pslverr(pslverr[1]), .prdata(prdata[63:32]), .irq(irq_uart),
      .txd(uart_tx), .rxd(uart_rx));
  apb_gpio u_gpio (.pclk(clk), .presetn(rst_n), .psel(psel[2]), .penable, .pwrite, .paddr, .pwdata, .pstrb,
      .pready(pready[2]), .pslverr(pslverr[2]), .prdata(prdata[95:64]), .irq(irq_gpio),
      .gpio_in, .gpio_out, .gpio_oe);
endmodule
