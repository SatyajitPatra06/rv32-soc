interface axil_if (input logic clk, input logic rst_n);
  logic awvalid, awready, wvalid, wready, bvalid, bready, arvalid, arready, rvalid, rready;
  logic [15:0] awaddr, araddr;
  logic [31:0] wdata, rdata;
  logic [3:0]  wstrb;
  logic [1:0]  bresp, rresp;
endinterface

// Passive view of the internal APB bus, used to learn the real access order
// when a read and a write are in flight together.
interface apb_if (input logic clk, input logic rst_n);
  logic [2:0]  psel;
  logic        penable, pwrite, pready, pslverr;
  logic [11:0] paddr;
  logic [31:0] pwdata, prdata;
  logic [3:0]  pstrb;
endinterface

interface pins_if (input logic clk, input logic rst_n);
  logic       uart_tx, uart_rx;
  logic [7:0] gpio_in, gpio_out, gpio_oe;
  logic       irq_timer, irq_uart, irq_gpio;
endinterface
