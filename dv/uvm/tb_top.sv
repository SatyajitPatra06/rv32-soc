module tb_top;
  import uvm_pkg::*;
  import periph_pkg::*;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  initial begin repeat (5) @(posedge clk); rst_n <= 1; end

  axil_if axil (clk, rst_n);
  apb_if  apb (clk, rst_n);
  pins_if pins (clk, rst_n);

  periph_subsys dut (
      .clk, .rst_n,
      .awvalid(axil.awvalid), .awready(axil.awready), .awaddr(axil.awaddr),
      .wvalid(axil.wvalid), .wready(axil.wready), .wdata(axil.wdata), .wstrb(axil.wstrb),
      .bvalid(axil.bvalid), .bready(axil.bready), .bresp(axil.bresp),
      .arvalid(axil.arvalid), .arready(axil.arready), .araddr(axil.araddr),
      .rvalid(axil.rvalid), .rready(axil.rready), .rdata(axil.rdata), .rresp(axil.rresp),
      .irq_timer(pins.irq_timer), .irq_uart(pins.irq_uart), .irq_gpio(pins.irq_gpio),
      .uart_tx(pins.uart_tx), .uart_rx(pins.uart_rx),
      .gpio_in(pins.gpio_in), .gpio_out(pins.gpio_out), .gpio_oe(pins.gpio_oe));

  assign apb.psel = dut.psel;       assign apb.penable = dut.penable;  assign apb.pwrite = dut.pwrite;
  assign apb.paddr = dut.paddr;     assign apb.pwdata = dut.pwdata;    assign apb.pstrb = dut.pstrb;
  assign apb.pready  = |(dut.psel & dut.pready);
  assign apb.pslverr = |(dut.psel & dut.pslverr);
  assign apb.prdata  = dut.psel[0] ? dut.prdata[31:0] : dut.psel[1] ? dut.prdata[63:32] : dut.prdata[95:64];

  initial begin
    pins.uart_rx = 1; pins.gpio_in = 0;
    uvm_config_db#(virtual axil_if)::set(null, "*", "axil", axil);
    uvm_config_db#(virtual apb_if)::set(null, "*", "apb", apb);
    uvm_config_db#(virtual pins_if)::set(null, "*", "pins", pins);
    uvm_root::get().set_timeout(20ms, 1);      // a hung test must fail, not wait forever
    run_test();
  end
endmodule
