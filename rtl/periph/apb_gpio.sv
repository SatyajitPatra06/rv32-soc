// 8-bit APB GPIO with rising-edge interrupts.
//  0x00 OUT   0x04 OE   0x08 IN (read only, synchronised)
//  0x0C IRQEN per-pin rising-edge enable   0x10 IRQSTAT write 1 to clear
module apb_gpio (
    input  logic        pclk,
    input  logic        presetn,
    input  logic        psel,
    input  logic        penable,
    input  logic        pwrite,
    input  logic [11:0] paddr,
    input  logic [31:0] pwdata,
    input  logic [3:0]  pstrb,
    output logic        pready,
    output logic        pslverr,
    output logic [31:0] prdata,
    output logic        irq,
    input  logic [7:0]  gpio_in,
    output logic [7:0]  gpio_out,
    output logic [7:0]  gpio_oe
);
  localparam logic [11:0] A_OUT = 12'h000, A_OE = 12'h004, A_IN = 12'h008,
                          A_IRQEN = 12'h00C, A_IRQSTAT = 12'h010;
  logic [7:0] meta, in_s, in_d, irqen, irqstat;

  logic access, bad, wr;
  assign access = psel && penable;
  always_comb begin
    case (paddr)
      A_OUT, A_OE, A_IRQEN, A_IRQSTAT: bad = pwrite && (pstrb != 4'hF);
      A_IN:                            bad = pwrite;
      default:                         bad = 1'b1;
    endcase
  end
  assign pready  = 1'b1;
  assign pslverr = access && bad;
  assign wr      = access && pwrite && !bad;
  assign irq     = |irqstat;

  always_comb begin
    case (paddr)
      A_OUT:     prdata = {24'b0, gpio_out};
      A_OE:      prdata = {24'b0, gpio_oe};
      A_IN:      prdata = {24'b0, in_s};
      A_IRQEN:   prdata = {24'b0, irqen};
      A_IRQSTAT: prdata = {24'b0, irqstat};
      default:   prdata = 32'b0;
    endcase
  end

  always_ff @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
      gpio_out <= '0; gpio_oe <= '0; irqen <= '0; irqstat <= '0;
      meta <= '0; in_s <= '0; in_d <= '0;
    end else begin
      meta <= gpio_in; in_s <= meta; in_d <= in_s;
      if (wr && paddr == A_OUT)   gpio_out <= pwdata[7:0];
      if (wr && paddr == A_OE)    gpio_oe  <= pwdata[7:0];
      if (wr && paddr == A_IRQEN) irqen    <= pwdata[7:0];
      irqstat <= (irqstat & ~((wr && paddr == A_IRQSTAT) ? pwdata[7:0] : 8'b0)) | (in_s & ~in_d & irqen);
    end
  end
endmodule
