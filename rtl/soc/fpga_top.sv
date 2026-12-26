// ULX3S (Lattice ECP5-85F) wrapper: 25 MHz oscillator, USB UART, LEDs, buttons.
module fpga_top (
    input  logic       clk_25mhz,
    input  logic [6:0] btn,
    output logic [7:0] led,
    output logic       ftdi_rxd,     // FPGA -> USB
    input  logic       ftdi_txd      // USB -> FPGA
);
  logic [7:0] gpio_out, gpio_oe;
  logic sleep;
  soc_top #(.INIT_FILE("build/fw.hex")) u_top (
      .clk(clk_25mhz), .arst_n(btn[0]), .uart_tx(ftdi_rxd), .uart_rx(ftdi_txd),
      .gpio_in(gpio_out), .gpio_out(gpio_out), .gpio_oe(gpio_oe), .core_sleep(sleep));
  assign led = {sleep, gpio_out[6:0] & gpio_oe[6:0]};
  logic unused;
  assign unused = ^btn[6:1];
endmodule
