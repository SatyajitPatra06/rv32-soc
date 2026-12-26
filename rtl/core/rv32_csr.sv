// Machine-mode CSRs, trap entry/return and interrupt selection.
module rv32_csr (
    input  logic        clk,
    input  logic        rst_n,
    // CSR instruction in MEM
    input  logic [11:0] addr,
    input  logic [1:0]  op,
    input  logic        wen,         // write side effect requested (rs1/zimm != 0 or RW)
    input  logic [31:0] wdata,
    input  logic        commit,      // instruction really executes this cycle
    output logic [31:0] rdata,
    output logic        illegal,
    // trap control
    input  logic        trap,
    input  logic        trap_is_irq,
    input  logic [3:0]  trap_cause,
    input  logic [31:2] trap_pc,
    input  logic [31:0] trap_val,
    input  logic        mret,
    output logic [31:0] mtvec,
    output logic [31:0] mepc,
    // interrupts
    input  logic        irq_timer,
    input  logic        irq_ext,
    output logic        irq_take,    // enabled, pending and globally unmasked
    output logic        irq_wake,    // enabled and pending (WFI ignores mstatus.MIE)
    output logic [3:0]  irq_cause,
    input  logic        retire
);
  logic        mie_q, mpie_q, mtie_q, meie_q;
  logic [31:2] mtvec_q, mepc_q;
  logic [31:0] mscratch_q, mtval_q;
  logic        mcause_irq_q;
  logic [3:0]  mcause_q;
  logic [63:0] mcycle_q, minstret_q;

  assign mtvec = {mtvec_q, 2'b00};
  assign mepc  = {mepc_q, 2'b00};

  logic timer_on, ext_on;
  assign timer_on  = irq_timer && mtie_q;
  assign ext_on    = irq_ext && meie_q;
  assign irq_wake  = timer_on || ext_on;
  assign irq_take  = irq_wake && mie_q;
  assign irq_cause = ext_on ? 4'd11 : 4'd7;   // external outranks timer

  logic known;
  always_comb begin
    known = 1'b1;
    rdata = 32'b0;
    case (addr)
      12'h300: rdata = {19'b0, 2'b11, 3'b0, mpie_q, 3'b0, mie_q, 3'b0};
      12'h301: rdata = 32'h4000_0100;                       // RV32I
      12'h304: rdata = {20'b0, meie_q, 3'b0, mtie_q, 7'b0};
      12'h305: rdata = {mtvec_q, 2'b00};
      12'h310: rdata = 32'b0;                               // mstatush
      12'h340: rdata = mscratch_q;
      12'h341: rdata = {mepc_q, 2'b00};
      12'h342: rdata = {mcause_irq_q, 27'b0, mcause_q};
      12'h343: rdata = mtval_q;
      12'h344: rdata = {20'b0, irq_ext, 3'b0, irq_timer, 7'b0};
      12'hB00, 12'hC00: rdata = mcycle_q[31:0];
      12'hB80, 12'hC80: rdata = mcycle_q[63:32];
      12'hB02, 12'hC02: rdata = minstret_q[31:0];
      12'hB82, 12'hC82: rdata = minstret_q[63:32];
      12'hF11, 12'hF12, 12'hF13, 12'hF14: rdata = 32'b0;    // vendor/arch/imp/hart id
      default: known = 1'b0;
    endcase
  end
  assign illegal = (op != rv32_pkg::CSR_NONE) && (!known || (wen && addr[11:10] == 2'b11));

  logic [31:0] wval;
  always_comb begin
    case (op)
      rv32_pkg::CSR_RS:  wval = rdata | wdata;
      rv32_pkg::CSR_RC:  wval = rdata & ~wdata;
      default: wval = wdata;
    endcase
  end

  logic do_write;
  assign do_write = commit && (op != rv32_pkg::CSR_NONE) && wen && !illegal;

  logic wr_instret;
  assign wr_instret = do_write && (addr == 12'hB02 || addr == 12'hB82);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mie_q <= 1'b0; mpie_q <= 1'b0; mtie_q <= 1'b0; meie_q <= 1'b0;
      mtvec_q <= '0; mepc_q <= '0; mscratch_q <= '0; mtval_q <= '0;
      mcause_irq_q <= 1'b0; mcause_q <= '0;
      mcycle_q <= '0; minstret_q <= '0;
    end else begin
      mcycle_q <= mcycle_q + 64'd1;
      // A write to either half suppresses this instruction's own increment,
      // so the next instruction reads back exactly the value written.
      if (retire && !wr_instret) minstret_q <= minstret_q + 64'd1;

      if (trap) begin
        mepc_q       <= trap_pc;
        mcause_irq_q <= trap_is_irq;
        mcause_q     <= trap_cause;
        mtval_q      <= trap_val;
        mpie_q       <= mie_q;
        mie_q        <= 1'b0;
      end else if (mret) begin
        mie_q  <= mpie_q;
        mpie_q <= 1'b1;
      end else if (do_write) begin
        case (addr)
          12'h300: begin mie_q <= wval[3]; mpie_q <= wval[7]; end
          12'h304: begin mtie_q <= wval[7]; meie_q <= wval[11]; end
          12'h305: mtvec_q    <= wval[31:2];
          12'h340: mscratch_q <= wval;
          12'h341: mepc_q     <= wval[31:2];
          12'h342: begin mcause_irq_q <= wval[31]; mcause_q <= wval[3:0]; end
          12'h343: mtval_q    <= wval;
          12'hB00: mcycle_q[31:0]    <= wval;
          12'hB80: mcycle_q[63:32]   <= wval;
          12'hB02: minstret_q[31:0]  <= wval;
          12'hB82: minstret_q[63:32] <= wval;
          default: ;
        endcase
      end
    end
  end
endmodule
