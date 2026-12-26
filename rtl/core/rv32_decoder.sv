// Instruction decoder: RV32I + Zicsr + Zifencei + MRET/WFI.
// Every output has a default, so no path can infer a latch, and anything
// that is not a recognised encoding raises `illegal`.
module rv32_decoder (
    input  logic [31:0] instr,
    output logic [31:0] imm,
    output logic [3:0]  alu_op,
    output logic        a_is_pc,     // operand A: 0 = rs1, 1 = pc
    output logic        b_is_imm,    // operand B: 0 = rs2, 1 = imm
    output logic        uses_rs1,
    output logic        uses_rs2,
    output logic        rd_we,
    output logic        is_load,
    output logic        is_store,
    output logic        is_branch,
    output logic        is_jal,
    output logic        is_jalr,
    output logic [1:0]  csr_op,
    output logic        csr_imm,     // source is the 5-bit zimm field
    output logic        is_ecall,
    output logic        is_ebreak,
    output logic        is_mret,
    output logic        is_wfi,
    output logic        is_fencei,
    output logic        illegal
);
  logic [6:0] opcode, funct7;
  logic [2:0] funct3;
  assign opcode = instr[6:0];
  assign funct3 = instr[14:12];
  assign funct7 = instr[31:25];

  logic [31:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  assign imm_i = {{20{instr[31]}}, instr[31:20]};
  assign imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
  assign imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
  assign imm_u = {instr[31:12], 12'b0};
  assign imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

  always_comb begin
    imm = imm_i;      alu_op = rv32_pkg::ALU_ADD;  a_is_pc = 1'b0;   b_is_imm = 1'b1;
    uses_rs1 = 1'b0;  uses_rs2 = 1'b0;   rd_we = 1'b0;
    is_load = 1'b0;   is_store = 1'b0;   is_branch = 1'b0;
    is_jal = 1'b0;    is_jalr = 1'b0;
    csr_op = rv32_pkg::CSR_NONE; csr_imm = 1'b0;
    is_ecall = 1'b0;  is_ebreak = 1'b0;  is_mret = 1'b0;
    is_wfi = 1'b0;    is_fencei = 1'b0;  illegal = 1'b0;

    case (opcode)
      rv32_pkg::OPC_LUI: begin
        imm = imm_u; alu_op = rv32_pkg::ALU_B; rd_we = 1'b1;
      end
      rv32_pkg::OPC_AUIPC: begin
        imm = imm_u; a_is_pc = 1'b1; rd_we = 1'b1;
      end
      rv32_pkg::OPC_JAL: begin
        imm = imm_j; is_jal = 1'b1; rd_we = 1'b1;
      end
      rv32_pkg::OPC_JALR: begin
        is_jalr = 1'b1; uses_rs1 = 1'b1; rd_we = 1'b1;
        illegal = (funct3 != 3'b000);
      end
      rv32_pkg::OPC_BRANCH: begin
        imm = imm_b; is_branch = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
        illegal = (funct3 == 3'b010) || (funct3 == 3'b011);
      end
      rv32_pkg::OPC_LOAD: begin
        is_load = 1'b1; uses_rs1 = 1'b1; rd_we = 1'b1;
        illegal = (funct3 == 3'b011) || (funct3 == 3'b110) || (funct3 == 3'b111);
      end
      rv32_pkg::OPC_STORE: begin
        imm = imm_s; is_store = 1'b1; uses_rs1 = 1'b1; uses_rs2 = 1'b1;
        illegal = (funct3 > 3'b010);
      end
      rv32_pkg::OPC_OPIMM: begin
        uses_rs1 = 1'b1; rd_we = 1'b1;
        case (funct3)
          3'b000: alu_op = rv32_pkg::ALU_ADD;
          3'b001: begin alu_op = rv32_pkg::ALU_SLL; illegal = (funct7 != 7'b0); end
          3'b010: alu_op = rv32_pkg::ALU_SLT;
          3'b011: alu_op = rv32_pkg::ALU_SLTU;
          3'b100: alu_op = rv32_pkg::ALU_XOR;
          3'b101: begin
            alu_op  = funct7[5] ? rv32_pkg::ALU_SRA : rv32_pkg::ALU_SRL;
            illegal = (funct7 != 7'b0000000) && (funct7 != 7'b0100000);
          end
          3'b110: alu_op = rv32_pkg::ALU_OR;
          default: alu_op = rv32_pkg::ALU_AND;
        endcase
      end
      rv32_pkg::OPC_OP: begin
        b_is_imm = 1'b0; uses_rs1 = 1'b1; uses_rs2 = 1'b1; rd_we = 1'b1;
        case (funct3)
          3'b000: alu_op = funct7[5] ? rv32_pkg::ALU_SUB : rv32_pkg::ALU_ADD;
          3'b001: alu_op = rv32_pkg::ALU_SLL;
          3'b010: alu_op = rv32_pkg::ALU_SLT;
          3'b011: alu_op = rv32_pkg::ALU_SLTU;
          3'b100: alu_op = rv32_pkg::ALU_XOR;
          3'b101: alu_op = funct7[5] ? rv32_pkg::ALU_SRA : rv32_pkg::ALU_SRL;
          3'b110: alu_op = rv32_pkg::ALU_OR;
          default: alu_op = rv32_pkg::ALU_AND;
        endcase
        illegal = !((funct7 == 7'b0000000) ||
                    (funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101)));
      end
      rv32_pkg::OPC_FENCE: begin
        // One hart and in-order memory accesses: FENCE is a NOP.
        is_fencei = (funct3 == 3'b001);
        illegal   = (funct3 != 3'b000) && (funct3 != 3'b001);
      end
      rv32_pkg::OPC_SYSTEM: begin
        if (funct3 == 3'b000) begin
          case (instr[31:7])
            {12'h000, 13'b0}: is_ecall  = 1'b1;
            {12'h001, 13'b0}: is_ebreak = 1'b1;
            {12'h302, 13'b0}: is_mret   = 1'b1;
            {12'h105, 13'b0}: is_wfi    = 1'b1;
            default:          illegal   = 1'b1;
          endcase
        end else begin
          csr_op   = funct3[1:0];          // 01 RW, 10 RS, 11 RC, 00 reserved
          csr_imm  = funct3[2];
          uses_rs1 = !funct3[2];
          rd_we    = 1'b1;
          illegal  = (funct3[1:0] == 2'b00);
        end
      end
      default: illegal = 1'b1;
    endcase
  end
endmodule
