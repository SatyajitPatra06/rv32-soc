// Combinational RV32I ALU.
module rv32_alu (
    input  logic [3:0]  op,
    input  logic [31:0] a,
    input  logic [31:0] b,
    output logic [31:0] y
);
  // $signed() on both operands is required for an arithmetic compare or shift.
  // `a >>> n` on an unsigned vector silently becomes a logical shift.
  logic signed [31:0] a_s;
  assign a_s = a;

  logic [31:0] sra_y;
  assign sra_y = a_s >>> b[4:0];

  always_comb begin
    case (op)
      rv32_pkg::ALU_ADD:  y = a + b;
      rv32_pkg::ALU_SUB:  y = a - b;
      rv32_pkg::ALU_SLL:  y = a << b[4:0];
      rv32_pkg::ALU_SLT:  y = {31'b0, $signed(a) < $signed(b)};
      rv32_pkg::ALU_SLTU: y = {31'b0, a < b};
      rv32_pkg::ALU_XOR:  y = a ^ b;
      rv32_pkg::ALU_SRL:  y = a >> b[4:0];
      rv32_pkg::ALU_SRA:  y = sra_y;
      rv32_pkg::ALU_OR:   y = a | b;
      rv32_pkg::ALU_AND:  y = a & b;
      rv32_pkg::ALU_B:    y = b;
      default:  y = 32'b0;
    endcase
  end
endmodule
