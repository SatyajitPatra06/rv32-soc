// Map generic flops to scan flops. SCD/SCE are tied off here and connected by
// dft/stitch.py, which also creates the scan ports.
module \$_DFF_P_ (input D, C, output Q);
  sky130_fd_sc_hd__sdfxtp_1 _TECHMAP_REPLACE_ (.CLK(C), .D(D), .SCD(1'b0), .SCE(1'b0), .Q(Q));
endmodule
module \$_DFF_PN0_ (input D, C, R, output Q);
  sky130_fd_sc_hd__sdfrtp_1 _TECHMAP_REPLACE_ (.CLK(C), .D(D), .SCD(1'b0), .SCE(1'b0), .RESET_B(R), .Q(Q));
endmodule
module \$_DFF_PN1_ (input D, C, R, output Q);
  sky130_fd_sc_hd__sdfstp_1 _TECHMAP_REPLACE_ (.CLK(C), .D(D), .SCD(1'b0), .SCE(1'b0), .SET_B(R), .Q(Q));
endmodule
