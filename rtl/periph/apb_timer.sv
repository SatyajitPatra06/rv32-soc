// 32-bit APB down-counter with prescaler, one-shot and periodic modes.
//
//  0x00 CTRL     [0] enable  [1] periodic  [2] interrupt enable
//  0x04 LOAD     period in ticks; a write also restarts VALUE
//  0x08 VALUE    current count (read only)
//  0x0C STATUS   [0] expired, write 1 to clear
//  0x10 PRESCALE one tick every PRESCALE+1 clocks
//
// With LOAD = N the timer expires exactly N ticks after it is enabled.
// Every register has a single always_ff driver.
module apb_timer (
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
    output logic        irq
);
  localparam logic [11:0] A_CTRL = 12'h000, A_LOAD = 12'h004, A_VALUE = 12'h008,
                          A_STATUS = 12'h00C, A_PRESCALE = 12'h010;

  logic [2:0]  ctrl;
  logic [31:0] load, value;
  logic [15:0] prescale, pcnt;
  logic        expired;

  // Partial-word writes are rejected rather than silently merged.
  logic access, wr, bad;
  assign access = psel && penable;
  always_comb begin
    case (paddr)
      A_CTRL, A_LOAD, A_STATUS, A_PRESCALE: bad = pwrite && (pstrb != 4'hF);
      A_VALUE:                              bad = pwrite;
      default:                              bad = 1'b1;
    endcase
  end
  assign pready  = 1'b1;
  assign pslverr = access && bad;
  assign wr      = access && pwrite && !bad;
  assign irq     = expired && ctrl[2];

  always_comb begin
    case (paddr)
      A_CTRL:     prdata = {29'b0, ctrl};
      A_LOAD:     prdata = load;
      A_VALUE:    prdata = value;
      A_STATUS:   prdata = {31'b0, expired};
      A_PRESCALE: prdata = {16'b0, prescale};
      default:    prdata = 32'b0;
    endcase
  end

  logic tick, last;
  assign tick = ctrl[0] && (pcnt == 16'd0);
  assign last = tick && (value <= 32'd1);

  always_ff @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
      ctrl <= '0; load <= '0; value <= '0; prescale <= '0; pcnt <= '0; expired <= 1'b0;
    end else begin
      // counting
      if (ctrl[0]) pcnt <= (pcnt == 16'd0) ? prescale : pcnt - 16'd1;
      if (tick) begin
        if (last) begin
          value <= load;
          if (!ctrl[1]) ctrl[0] <= 1'b0;
        end else value <= value - 32'd1;
      end
      // a new expiry beats a clear in the same cycle, so no event is lost
      if (last)                                         expired <= 1'b1;
      else if (wr && paddr == A_STATUS && pwdata[0])    expired <= 1'b0;
      // software writes win over counting
      if (wr) begin
        case (paddr)
          A_CTRL: begin
            ctrl <= pwdata[2:0];
            if (!ctrl[0] && pwdata[0]) pcnt <= prescale;   // full first tick
          end
          A_LOAD: begin load <= pwdata; value <= pwdata; pcnt <= prescale; end
          A_PRESCALE: begin prescale <= pwdata[15:0]; pcnt <= pwdata[15:0]; end
          default: ;
        endcase
      end
    end
  end
endmodule
