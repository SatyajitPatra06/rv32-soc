// Five-stage in-order RV32I_Zicsr_Zifencei core (machine mode only).
//
//   IF   pc register, instruction arrives from a synchronous-read memory
//   ID   decode, register read, load-use hazard detection
//   EX   forwarding, ALU, branch decision (2-cycle taken-branch penalty)
//   MEM  data bus, CSRs, traps and interrupts (single commit point)
//   WB   register write
//
// All architectural side effects other than the register write happen in MEM,
// so an exception or interrupt taken there is precise: every older
// instruction has finished and every younger one can simply be flushed.
module rv32_core #(
    parameter logic [31:0] RESET_PC = 32'h8000_0000
) (
    input  logic        clk,
    input  logic        rst_n,
    // instruction memory: rdata belongs to the address of the previous cycle
    output logic [31:0] imem_addr,
    input  logic [31:0] imem_rdata,
    // data bus: req and its payload stay stable until ack
    output logic        dmem_req,
    output logic        dmem_we,
    output logic [31:0] dmem_addr,
    output logic [31:0] dmem_wdata,
    output logic [3:0]  dmem_wstrb,
    input  logic        dmem_ack,
    input  logic        dmem_err,
    input  logic [31:0] dmem_rdata,
    // interrupts and sleep
    input  logic        irq_timer,
    input  logic        irq_ext,
    output logic        sleeping,
    // retirement trace (used by the lockstep checker)
    output logic        rvfi_valid,
    output logic [31:0] rvfi_pc,
    output logic [31:0] rvfi_instr,
    output logic [4:0]  rvfi_rd,
    output logic [31:0] rvfi_rd_wdata,
    output logic        rvfi_trap,
    output logic        rvfi_intr
);
  // ------------------------------------------------------------ pipeline control
  logic mem_stall;      // MEM waits for the bus or sleeps: everything freezes
  logic load_use;       // ID needs a value that EX will only have after MEM
  logic ex_redirect;    // taken branch or jump leaves EX
  logic mem_redirect;   // trap, MRET or FENCE.I leaves MEM
  logic [31:0] ex_target, mem_target;

  // ------------------------------------------------------------ IF
  logic [31:0] pc_q, pc_next;
  logic        if_valid_q;

  always_comb begin
    if (mem_redirect)                              pc_next = mem_target;
    else if (ex_redirect)                          pc_next = ex_target;
    else if (mem_stall || load_use || !if_valid_q) pc_next = pc_q;
    else                                           pc_next = pc_q + 32'd4;
  end
  assign imem_addr = pc_next;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc_q       <= RESET_PC;
      if_valid_q <= 1'b0;
    end else begin
      pc_q       <= pc_next;
      if_valid_q <= 1'b1;
    end
  end

  // ------------------------------------------------------------ ID
  logic        id_valid_q;
  logic [31:0] id_pc_q, id_instr_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      id_valid_q <= 1'b0;
      id_pc_q    <= '0;
      id_instr_q <= '0;
    end else if (mem_redirect || ex_redirect) begin
      id_valid_q <= 1'b0;
    end else if (!mem_stall && !load_use) begin
      id_valid_q <= if_valid_q;
      id_pc_q    <= pc_q;
      id_instr_q <= imem_rdata;
    end
  end

  logic [31:0] id_imm;
  logic [3:0]  id_alu_op;
  logic        id_a_is_pc, id_b_is_imm, id_uses_rs1, id_uses_rs2, id_rd_we;
  logic        id_load, id_store, id_branch, id_jal, id_jalr;
  logic [1:0]  id_csr_op;
  logic        id_csr_imm, id_ecall, id_ebreak, id_mret, id_wfi, id_fencei, id_illegal;

  rv32_decoder u_decoder (
      .instr(id_instr_q), .imm(id_imm), .alu_op(id_alu_op), .a_is_pc(id_a_is_pc),
      .b_is_imm(id_b_is_imm), .uses_rs1(id_uses_rs1), .uses_rs2(id_uses_rs2),
      .rd_we(id_rd_we), .is_load(id_load), .is_store(id_store), .is_branch(id_branch),
      .is_jal(id_jal), .is_jalr(id_jalr), .csr_op(id_csr_op), .csr_imm(id_csr_imm),
      .is_ecall(id_ecall), .is_ebreak(id_ebreak), .is_mret(id_mret), .is_wfi(id_wfi),
      .is_fencei(id_fencei), .illegal(id_illegal)
  );

  logic        wb_we_q;
  logic [4:0]  wb_rd_q;
  logic [31:0] wb_data_q;
  logic [31:0] id_rs1_data, id_rs2_data;

  rv32_regfile u_regfile (
      .clk(clk), .we(wb_we_q), .waddr(wb_rd_q), .wdata(wb_data_q),
      .raddr1(id_instr_q[19:15]), .rdata1(id_rs1_data),
      .raddr2(id_instr_q[24:20]), .rdata2(id_rs2_data)
  );

  // ------------------------------------------------------------ EX
  logic        ex_valid_q;
  logic [31:0] ex_pc_q, ex_instr_q, ex_imm_q, ex_rs1_q, ex_rs2_q;
  logic [3:0]  ex_alu_op_q;
  logic        ex_a_is_pc_q, ex_b_is_imm_q, ex_rd_we_q;
  logic        ex_load_q, ex_store_q, ex_branch_q, ex_jal_q, ex_jalr_q;
  logic [1:0]  ex_csr_op_q;
  logic        ex_csr_imm_q, ex_ecall_q, ex_ebreak_q, ex_mret_q, ex_wfi_q;
  logic        ex_fencei_q, ex_illegal_q;

  assign load_use = id_valid_q && ex_valid_q && ex_rd_we_q && (ex_instr_q[11:7] != 5'd0) &&
                    (ex_load_q || ex_csr_op_q != rv32_pkg::CSR_NONE) &&
                    ((id_uses_rs1 && id_instr_q[19:15] == ex_instr_q[11:7]) ||
                     (id_uses_rs2 && id_instr_q[24:20] == ex_instr_q[11:7]));

  logic [31:0] ex_rs1, ex_rs2;     // operands after forwarding

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ex_valid_q <= 1'b0;
      ex_pc_q <= '0; ex_instr_q <= '0; ex_imm_q <= '0; ex_rs1_q <= '0; ex_rs2_q <= '0;
      ex_alu_op_q <= '0; ex_a_is_pc_q <= 1'b0; ex_b_is_imm_q <= 1'b0; ex_rd_we_q <= 1'b0;
      ex_load_q <= 1'b0; ex_store_q <= 1'b0; ex_branch_q <= 1'b0;
      ex_jal_q <= 1'b0; ex_jalr_q <= 1'b0; ex_csr_op_q <= rv32_pkg::CSR_NONE; ex_csr_imm_q <= 1'b0;
      ex_ecall_q <= 1'b0; ex_ebreak_q <= 1'b0; ex_mret_q <= 1'b0; ex_wfi_q <= 1'b0;
      ex_fencei_q <= 1'b0; ex_illegal_q <= 1'b0;
    end else if (mem_redirect) begin
      ex_valid_q <= 1'b0;
    end else if (mem_stall) begin
      // WB drains while we are frozen, so a value being forwarded from WB
      // would be lost. Capture the resolved operands instead.
      ex_rs1_q <= ex_rs1;
      ex_rs2_q <= ex_rs2;
    end else if (ex_redirect || load_use) begin
      ex_valid_q <= 1'b0;
    end else begin
      ex_valid_q <= id_valid_q;
      ex_pc_q <= id_pc_q; ex_instr_q <= id_instr_q; ex_imm_q <= id_imm;
      ex_rs1_q <= id_rs1_data; ex_rs2_q <= id_rs2_data;
      ex_alu_op_q <= id_alu_op; ex_a_is_pc_q <= id_a_is_pc; ex_b_is_imm_q <= id_b_is_imm;
      ex_rd_we_q <= id_rd_we;
      ex_load_q <= id_load; ex_store_q <= id_store; ex_branch_q <= id_branch;
      ex_jal_q <= id_jal; ex_jalr_q <= id_jalr; ex_csr_op_q <= id_csr_op;
      ex_csr_imm_q <= id_csr_imm; ex_ecall_q <= id_ecall; ex_ebreak_q <= id_ebreak;
      ex_mret_q <= id_mret; ex_wfi_q <= id_wfi; ex_fencei_q <= id_fencei;
      ex_illegal_q <= id_illegal;
    end
  end

  // forwarding: the youngest older producer wins, so MEM is checked first
  logic        mem_fwd_ok;
  logic [31:0] mem_result_q, mem_instr_q;
  always_comb begin
    ex_rs1 = ex_rs1_q;
    if (ex_instr_q[19:15] != 5'd0) begin
      if (mem_fwd_ok && mem_instr_q[11:7] == ex_instr_q[19:15])   ex_rs1 = mem_result_q;
      else if (wb_we_q && wb_rd_q == ex_instr_q[19:15])           ex_rs1 = wb_data_q;
    end
    ex_rs2 = ex_rs2_q;
    if (ex_instr_q[24:20] != 5'd0) begin
      if (mem_fwd_ok && mem_instr_q[11:7] == ex_instr_q[24:20])   ex_rs2 = mem_result_q;
      else if (wb_we_q && wb_rd_q == ex_instr_q[24:20])           ex_rs2 = wb_data_q;
    end
  end

  logic [31:0] alu_y;
  rv32_alu u_alu (
      .op(ex_alu_op_q),
      .a (ex_a_is_pc_q ? ex_pc_q : ex_rs1),
      .b (ex_b_is_imm_q ? ex_imm_q : ex_rs2),
      .y (alu_y)
  );

  logic br_taken;
  always_comb begin
    case (ex_instr_q[14:12])
      3'b000:  br_taken = (ex_rs1 == ex_rs2);
      3'b001:  br_taken = (ex_rs1 != ex_rs2);
      3'b100:  br_taken = ($signed(ex_rs1) < $signed(ex_rs2));
      3'b101:  br_taken = ($signed(ex_rs1) >= $signed(ex_rs2));
      3'b110:  br_taken = (ex_rs1 < ex_rs2);
      3'b111:  br_taken = (ex_rs1 >= ex_rs2);
      default: br_taken = 1'b0;
    endcase
  end

  logic        ex_jump, ex_misalign_fetch;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [31:0] ex_sum;             // bit 0 is dropped by design
  /* verilator lint_on UNUSEDSIGNAL */
  assign ex_sum    = (ex_jalr_q ? ex_rs1 : ex_pc_q) + ex_imm_q;
  assign ex_target = {ex_sum[31:1], 1'b0};            // JALR clears bit 0
  assign ex_jump   = ex_jal_q || ex_jalr_q || (ex_branch_q && br_taken);
  assign ex_misalign_fetch = ex_jump && ex_target[1];
  assign ex_redirect = ex_valid_q && ex_jump && !ex_illegal_q && !ex_misalign_fetch &&
                       !mem_stall && !mem_redirect;

  // ------------------------------------------------------------ MEM
  logic        mem_valid_q;
  logic [31:0] mem_pc_q, mem_store_q;
  logic        mem_rd_we_q, mem_load_q, mem_store_en_q;
  logic [1:0]  mem_csr_op_q;
  logic        mem_mret_q, mem_wfi_q, mem_fencei_q;
  logic        mem_exc_q;
  logic [3:0]  mem_exc_code_q;
  logic [31:0] mem_exc_val_q;

  // exceptions already known at the end of EX
  logic        ex_exc;
  logic [3:0]  ex_exc_code;
  logic [31:0] ex_exc_val;
  logic        ex_misalign_data;
  always_comb begin
    case (ex_instr_q[13:12])
      2'b00:   ex_misalign_data = 1'b0;
      2'b01:   ex_misalign_data = alu_y[0];
      default: ex_misalign_data = |alu_y[1:0];
    endcase
    ex_exc = 1'b1; ex_exc_code = rv32_pkg::EXC_ILLEGAL; ex_exc_val = 32'b0;
    if (ex_illegal_q)            begin ex_exc_code = rv32_pkg::EXC_ILLEGAL;          ex_exc_val = ex_instr_q; end
    else if (ex_misalign_fetch)  begin ex_exc_code = rv32_pkg::EXC_INSTR_MISALIGNED; ex_exc_val = ex_target;  end
    else if (ex_ecall_q)               ex_exc_code = rv32_pkg::EXC_ECALL_M;
    else if (ex_ebreak_q)        begin ex_exc_code = rv32_pkg::EXC_BREAKPOINT;       ex_exc_val = ex_pc_q;    end
    else if (ex_load_q && ex_misalign_data)
                                 begin ex_exc_code = rv32_pkg::EXC_LOAD_MISALIGNED;  ex_exc_val = alu_y;      end
    else if (ex_store_q && ex_misalign_data)
                                 begin ex_exc_code = rv32_pkg::EXC_STORE_MISALIGNED; ex_exc_val = alu_y;      end
    else                               ex_exc = 1'b0;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mem_valid_q <= 1'b0;
      mem_pc_q <= '0; mem_instr_q <= '0; mem_result_q <= '0; mem_store_q <= '0;
      mem_rd_we_q <= 1'b0; mem_load_q <= 1'b0; mem_store_en_q <= 1'b0;
      mem_csr_op_q <= rv32_pkg::CSR_NONE; mem_mret_q <= 1'b0; mem_wfi_q <= 1'b0; mem_fencei_q <= 1'b0;
      mem_exc_q <= 1'b0; mem_exc_code_q <= '0; mem_exc_val_q <= '0;
    end else if (mem_redirect) begin
      mem_valid_q <= 1'b0;
    end else if (!mem_stall) begin
      mem_valid_q    <= ex_valid_q;
      mem_pc_q       <= ex_pc_q;
      mem_instr_q    <= ex_instr_q;
      mem_store_q    <= ex_rs2;
      mem_rd_we_q    <= ex_rd_we_q;
      mem_load_q     <= ex_load_q;
      mem_store_en_q <= ex_store_q;
      mem_csr_op_q   <= ex_csr_op_q;
      mem_mret_q     <= ex_mret_q;
      mem_wfi_q      <= ex_wfi_q;
      mem_fencei_q   <= ex_fencei_q;
      mem_exc_q      <= ex_exc;
      mem_exc_code_q <= ex_exc_code;
      mem_exc_val_q  <= ex_exc_val;
      if (ex_jal_q || ex_jalr_q)        mem_result_q <= ex_pc_q + 32'd4;
      else if (ex_csr_op_q != rv32_pkg::CSR_NONE) mem_result_q <= ex_csr_imm_q ? {27'b0, ex_instr_q[19:15]}
                                                                     : ex_rs1;
      else                              mem_result_q <= alu_y;
    end
  end
  assign mem_fwd_ok = mem_valid_q && mem_rd_we_q && !mem_load_q && (mem_csr_op_q == rv32_pkg::CSR_NONE);

  // --- traps
  logic        irq_take, irq_wake, take_irq, csr_illegal, bus_fault, take_exc, take_trap;
  logic        inflight_q;            // a bus access has started and must complete
  logic [3:0]  irq_cause, trap_cause;
  logic [31:0] trap_val, csr_rdata, mtvec, mepc;
  logic        mem_access;

  assign take_irq   = mem_valid_q && irq_take && !inflight_q && !mem_wfi_q;
  assign mem_access = mem_valid_q && (mem_load_q || mem_store_en_q) && !mem_exc_q && !take_irq;
  assign bus_fault  = mem_access && dmem_ack && dmem_err;
  assign take_exc   = mem_valid_q && !take_irq && (mem_exc_q || csr_illegal || bus_fault);
  assign take_trap  = take_irq || take_exc;

  always_comb begin
    trap_val = 32'b0;
    if (take_irq)         trap_cause = irq_cause;
    else if (mem_exc_q)   begin trap_cause = mem_exc_code_q; trap_val = mem_exc_val_q; end
    else if (csr_illegal) begin trap_cause = rv32_pkg::EXC_ILLEGAL;    trap_val = mem_instr_q;   end
    else begin
      trap_cause = mem_load_q ? rv32_pkg::EXC_LOAD_FAULT : rv32_pkg::EXC_STORE_FAULT;
      trap_val   = mem_result_q;
    end
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) inflight_q <= 1'b0;
    else        inflight_q <= mem_access && !dmem_ack;
  end

  logic wfi_wait;
  assign wfi_wait  = mem_valid_q && mem_wfi_q && !mem_exc_q && !irq_wake;
  assign mem_stall = (mem_access && !dmem_ack) || wfi_wait;
  assign sleeping  = wfi_wait;

  logic mem_commit;                   // instruction in MEM completes without a trap
  assign mem_commit = mem_valid_q && !mem_stall && !take_trap;

  rv32_csr u_csr (
      .clk(clk), .rst_n(rst_n),
      .addr(mem_instr_q[31:20]),
      .op(mem_valid_q && !mem_exc_q ? mem_csr_op_q : rv32_pkg::CSR_NONE),
      .wen(mem_csr_op_q == rv32_pkg::CSR_RW || mem_instr_q[19:15] != 5'd0),
      .wdata(mem_result_q), .commit(mem_commit), .rdata(csr_rdata), .illegal(csr_illegal),
      .trap(take_trap), .trap_is_irq(take_irq), .trap_cause(trap_cause),
      .trap_pc(mem_pc_q[31:2]), .trap_val(trap_val), .mret(mem_commit && mem_mret_q),
      .mtvec(mtvec), .mepc(mepc),
      .irq_timer(irq_timer), .irq_ext(irq_ext),
      .irq_take(irq_take), .irq_wake(irq_wake), .irq_cause(irq_cause),
      .retire(mem_commit)
  );

  assign mem_redirect = take_trap || (mem_commit && (mem_mret_q || mem_fencei_q));
  always_comb begin
    if (take_trap)       mem_target = mtvec;
    else if (mem_mret_q) mem_target = mepc;
    else                 mem_target = mem_pc_q + 32'd4;
  end

  // --- data alignment
  logic [1:0] off;
  assign off        = mem_result_q[1:0];
  assign dmem_req   = mem_access;
  assign dmem_we    = mem_store_en_q;
  assign dmem_addr  = {mem_result_q[31:2], 2'b00};
  always_comb begin
    case (mem_instr_q[13:12])
      2'b00:   begin dmem_wdata = {4{mem_store_q[7:0]}};  dmem_wstrb = 4'b0001 << off; end
      2'b01:   begin dmem_wdata = {2{mem_store_q[15:0]}}; dmem_wstrb = off[1] ? 4'b1100 : 4'b0011; end
      default: begin dmem_wdata = mem_store_q;            dmem_wstrb = 4'b1111; end
    endcase
    if (!mem_store_en_q) dmem_wstrb = 4'b0000;
  end

  logic [31:0] load_shift, load_data;
  assign load_shift = dmem_rdata >> {off, 3'b000};
  always_comb begin
    case (mem_instr_q[14:12])
      3'b000:  load_data = {{24{load_shift[7]}},  load_shift[7:0]};
      3'b001:  load_data = {{16{load_shift[15]}}, load_shift[15:0]};
      3'b100:  load_data = {24'b0, load_shift[7:0]};
      3'b101:  load_data = {16'b0, load_shift[15:0]};
      default: load_data = load_shift;
    endcase
  end

  // ------------------------------------------------------------ WB
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wb_we_q <= 1'b0; wb_rd_q <= '0; wb_data_q <= '0;
    end else begin
      wb_we_q <= mem_commit && mem_rd_we_q && (mem_instr_q[11:7] != 5'd0);
      wb_rd_q <= mem_instr_q[11:7];
      if (mem_load_q)                    wb_data_q <= load_data;
      else if (mem_csr_op_q != rv32_pkg::CSR_NONE) wb_data_q <= csr_rdata;
      else                               wb_data_q <= mem_result_q;
    end
  end

  // ------------------------------------------------------------ trace
  always_comb begin
    rvfi_valid    = mem_commit || take_trap;
    rvfi_pc       = mem_pc_q;
    rvfi_instr    = mem_instr_q;
    rvfi_trap     = take_exc;
    rvfi_intr     = take_irq;
    rvfi_rd       = (mem_commit && mem_rd_we_q) ? mem_instr_q[11:7] : 5'd0;
    if (rvfi_rd == 5'd0)               rvfi_rd_wdata = 32'b0;
    else if (mem_load_q)               rvfi_rd_wdata = load_data;
    else if (mem_csr_op_q != rv32_pkg::CSR_NONE) rvfi_rd_wdata = csr_rdata;
    else                               rvfi_rd_wdata = mem_result_q;
  end
endmodule
