// APB UART: 8N1 cores plus 8-entry TX and RX FIFOs.
//
//  0x00 DATA    write: push to TX FIFO   read: pop from RX FIFO
//  0x04 STATUS  [0] tx_empty [1] tx_full [2] rx_valid [3] rx_full [4] tx_busy
//               [8] overrun  [9] frame error  (write 1 to clear)
//  0x08 DIV     clocks per 16x oversampling tick
//  0x0C IRQEN   [0] rx_valid  [1] tx_empty
// Pushing to a full TX FIFO or popping an empty RX FIFO returns PSLVERR.
module apb_uart (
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
    output logic        txd,
    input  logic        rxd
);
  localparam logic [11:0] A_DATA = 12'h000, A_STATUS = 12'h004, A_DIV = 12'h008, A_IRQEN = 12'h00C;

  logic [15:0] div;
  logic [1:0]  irqen;
  logic        overrun, ferr;
  logic        tx_full, tx_empty, rx_full, rx_empty, tx_busy, tx_start, tick;
  logic [7:0]  tx_byte, rx_byte, rx_head;
  logic        rx_done, rx_ferr;

  logic access, bad, wr, rd;
  assign access = psel && penable;
  always_comb begin
    case (paddr)
      A_DATA:                   bad = pwrite ? (tx_full || !pstrb[0]) : rx_empty;
      A_STATUS, A_DIV, A_IRQEN: bad = pwrite && (pstrb != 4'hF);
      default:                  bad = 1'b1;
    endcase
  end
  assign pready  = 1'b1;
  assign pslverr = access && bad;
  assign wr      = access && pwrite && !bad;
  assign rd      = access && !pwrite && !bad;
  assign irq     = (irqen[0] && !rx_empty) || (irqen[1] && tx_empty);

  always_comb begin
    case (paddr)
      A_DATA:   prdata = {24'b0, rx_empty ? 8'b0 : rx_head};
      A_STATUS: prdata = {22'b0, ferr, overrun, 3'b0, tx_busy, rx_full, !rx_empty, tx_full, tx_empty};
      A_DIV:    prdata = {16'b0, div};
      A_IRQEN:  prdata = {30'b0, irqen};
      default:  prdata = 32'b0;
    endcase
  end

  always_ff @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
      div <= 16'd27; irqen <= '0; overrun <= 1'b0; ferr <= 1'b0;   // 115200 baud at 50 MHz
    end else begin
      if (wr && paddr == A_DIV)   div   <= pwdata[15:0];
      if (wr && paddr == A_IRQEN) irqen <= pwdata[1:0];
      if (rx_done && rx_full)                          overrun <= 1'b1;
      else if (wr && paddr == A_STATUS && pwdata[8])   overrun <= 1'b0;
      if (rx_done && rx_ferr)                          ferr <= 1'b1;
      else if (wr && paddr == A_STATUS && pwdata[9])   ferr <= 1'b0;
    end
  end

  assign tx_start = !tx_empty && !tx_busy;

  sync_fifo #(.WIDTH(8), .DEPTH(8)) u_txf (
      .clk(pclk), .rst_n(presetn), .push(wr && paddr == A_DATA), .din(pwdata[7:0]),
      .pop(tx_start), .dout(tx_byte), .full(tx_full), .empty(tx_empty));
  sync_fifo #(.WIDTH(8), .DEPTH(8)) u_rxf (
      .clk(pclk), .rst_n(presetn), .push(rx_done && !rx_ferr), .din(rx_byte),
      .pop(rd && paddr == A_DATA), .dout(rx_head), .full(rx_full), .empty(rx_empty));

  uart_baud_gen u_baud (.clk(pclk), .rst_n(presetn), .divisor(div), .tick(tick));
  /* verilator lint_off PINCONNECTEMPTY */
  uart_tx u_tx (.clk(pclk), .rst_n(presetn), .tick(tick), .tx_start(tx_start), .tx_data(tx_byte),
                .tx(txd), .tx_busy(tx_busy), .tx_done());
  /* verilator lint_on PINCONNECTEMPTY */
  uart_rx u_rx (.clk(pclk), .rst_n(presetn), .tick(tick), .rx(rxd), .rx_data(rx_byte),
                .rx_valid(rx_done), .frame_error(rx_ferr));
endmodule
