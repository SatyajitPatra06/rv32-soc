// AXI4-Lite slave to APB4 master bridge with N_SLAVES 4 KiB windows.
//  - AW and W are accepted independently and in any order
//  - reads and writes are arbitrated round-robin, so neither can starve
//  - PSLVERR becomes SLVERR; an unmapped window gives DECERR with no APB cycle
module axil_to_apb #(
    parameter int N_SLAVES = 3
) (
    input  logic                clk,
    input  logic                rst_n,
    input  logic                awvalid,
    output logic                awready,
    input  logic [15:0]         awaddr,
    input  logic                wvalid,
    output logic                wready,
    input  logic [31:0]         wdata,
    input  logic [3:0]          wstrb,
    output logic                bvalid,
    input  logic                bready,
    output logic [1:0]          bresp,
    input  logic                arvalid,
    output logic                arready,
    input  logic [15:0]         araddr,
    output logic                rvalid,
    input  logic                rready,
    output logic [31:0]         rdata,
    output logic [1:0]          rresp,
    output logic [N_SLAVES-1:0] psel,
    output logic                penable,
    output logic                pwrite,
    output logic [11:0]         paddr,
    output logic [31:0]         pwdata,
    output logic [3:0]          pstrb,
    input  logic [N_SLAVES-1:0] pready,
    input  logic [N_SLAVES-1:0] pslverr,
    input  logic [N_SLAVES*32-1:0] prdata
);
  localparam logic [1:0] OKAY = 2'b00, SLVERR = 2'b10, DECERR = 2'b11;
  localparam logic [1:0] IDLE = 2'd0, SETUP = 2'd1, ACCESS = 2'd2;

  logic        aw_full, w_full, ar_full, last_was_write;
  logic [15:0] aw_q, ar_q;
  logic [31:0] w_q;
  logic [3:0]  strb_q;
  logic [1:0]  state;

  assign awready = !aw_full;
  assign wready  = !w_full;
  assign arready = !ar_full;

  // A new access starts only when its response slot is free.
  logic can_w, can_r, go_w, go_r;
  assign can_w = aw_full && w_full && !bvalid;
  assign can_r = ar_full && !rvalid;
  assign go_w  = (state == IDLE) && can_w && (!can_r || !last_was_write);
  assign go_r  = (state == IDLE) && can_r && !go_w;

  logic [3:0] win;
  assign win = go_w ? aw_q[15:12] : ar_q[15:12];
  logic hit;
  assign hit = (win < N_SLAVES[3:0]);

  logic        s_ready, s_err;
  logic [31:0] s_rdata;
  always_comb begin
    s_ready = 1'b0; s_err = 1'b0; s_rdata = 32'b0;
    for (int i = 0; i < N_SLAVES; i++)
      if (psel[i]) begin
        s_ready = pready[i]; s_err = pslverr[i]; s_rdata = prdata[32*i +: 32];
      end
  end

  logic done;
  assign done = (state == ACCESS) && s_ready;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      aw_full <= 1'b0; w_full <= 1'b0; ar_full <= 1'b0; last_was_write <= 1'b0;
      aw_q <= '0; ar_q <= '0; w_q <= '0; strb_q <= '0;
      state <= IDLE; psel <= '0; penable <= 1'b0; pwrite <= 1'b0;
      paddr <= '0; pwdata <= '0; pstrb <= '0;
      bvalid <= 1'b0; bresp <= OKAY; rvalid <= 1'b0; rresp <= OKAY; rdata <= '0;
    end else begin
      if (awvalid && awready) begin aw_full <= 1'b1; aw_q <= awaddr; end
      if (wvalid && wready)   begin w_full  <= 1'b1; w_q <= wdata; strb_q <= wstrb; end
      if (arvalid && arready) begin ar_full <= 1'b1; ar_q <= araddr; end
      if (bvalid && bready) bvalid <= 1'b0;
      if (rvalid && rready) rvalid <= 1'b0;

      case (state)
        IDLE: if (go_w || go_r) begin
          last_was_write <= go_w;
          if (hit) begin
            state  <= SETUP;
            for (int i = 0; i < N_SLAVES; i++) psel[i] <= (win == i[3:0]);
            pwrite <= go_w;
            paddr  <= go_w ? aw_q[11:0] : ar_q[11:0];
            pwdata <= go_w ? w_q : 32'b0;
            pstrb  <= go_w ? strb_q : 4'b0;
          end else if (go_w) begin
            bvalid <= 1'b1; bresp <= DECERR; aw_full <= 1'b0; w_full <= 1'b0;
          end else begin
            rvalid <= 1'b1; rresp <= DECERR; rdata <= '0; ar_full <= 1'b0;
          end
        end
        SETUP: begin state <= ACCESS; penable <= 1'b1; end
        ACCESS: if (done) begin
          state <= IDLE; psel <= '0; penable <= 1'b0;
          if (pwrite) begin
            bvalid <= 1'b1; bresp <= s_err ? SLVERR : OKAY; aw_full <= 1'b0; w_full <= 1'b0;
          end else begin
            rvalid <= 1'b1; rresp <= s_err ? SLVERR : OKAY; rdata <= s_rdata; ar_full <= 1'b0;
          end
        end
        default: state <= IDLE;
      endcase
    end
  end
endmodule
