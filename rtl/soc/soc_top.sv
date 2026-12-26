// Complete system: soc_core plus its RAM.
module soc_top #(
    parameter INIT_FILE = "",
    parameter bit TEST_MODE = 1'b0     // 1 keeps the core clock running (power comparison)
) (
    input  logic       clk,
    input  logic       arst_n,
    output logic       uart_tx,
    input  logic       uart_rx,
    input  logic [7:0] gpio_in,
    output logic [7:0] gpio_out,
    output logic [7:0] gpio_oe,
    output logic       core_sleep
);
  logic [13:0] ram_i_addr, ram_d_addr;
  logic [31:0] ram_i_rdata, ram_d_wdata, ram_d_rdata;
  logic        ram_d_en;
  logic [3:0]  ram_d_wstrb;
  soc_core u_soc (.test_mode(TEST_MODE), .*);
  tcm_ram #(.INIT_FILE(INIT_FILE)) u_ram (
      .clk, .i_addr(ram_i_addr), .i_rdata(ram_i_rdata), .d_en(ram_d_en), .d_wstrb(ram_d_wstrb),
      .d_addr(ram_d_addr), .d_wdata(ram_d_wdata), .d_rdata(ram_d_rdata));
endmodule
