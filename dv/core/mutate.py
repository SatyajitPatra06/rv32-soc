#!/usr/bin/env python3
"""Mutation test: inject known bugs into a copy of the core and check that the
random lockstep regression catches every one. A bench that cannot fail proves
nothing, so this measures the bench rather than the design."""
import glob, os, shutil, subprocess, sys

MUTANTS = [
    ("rv32_alu.sv", "a_s >>> b[4:0]", "a >>> b[4:0]", "SRA behaves as SRL"),
    ("rv32_core.sv", "ex_rs1_q <= ex_rs1;", "ex_rs1_q <= ex_rs1_q;", "forwarded value lost during a stall"),
    ("rv32_core.sv", "(ex_load_q || ex_csr_op_q != rv32_pkg::CSR_NONE) &&", "(ex_csr_op_q != rv32_pkg::CSR_NONE) &&", "no load-use stall"),
    ("rv32_core.sv", "(ex_load_q || ex_csr_op_q != rv32_pkg::CSR_NONE) &&", "ex_load_q &&", "no CSR-use stall"),
    ("rv32_core.sv", "{4{mem_store_q[7:0]}}", "mem_store_q", "SB ignores the byte lane"),
    ("rv32_core.sv", "{ex_sum[31:1], 1'b0}", "ex_sum", "JALR keeps bit 0"),
    ("rv32_core.sv", "&& !inflight_q && !mem_wfi_q", "&& !mem_wfi_q", "interrupt aborts a bus access"),
    ("rv32_csr.sv", "mpie_q       <= mie_q", "mpie_q       <= 1'b1", "trap does not save MIE"),
    ("rv32_csr.sv", "irq_wake && mie_q", "irq_wake", "interrupt ignores the global mask"),
    ("rv32_regfile.sv", "regs [1:31]", "regs [1:30]", "x31 missing"),
    ("rv32_regfile.sv", "we && waddr == raddr2", "1'b0", "no WB to ID bypass on rs2"),
    ("rv32_core.sv", "$signed(ex_rs1) < $signed(ex_rs2)", "ex_rs1 < ex_rs2", "BLT compares unsigned"),
]
FILES = ["pkg", "alu", "regfile", "decoder", "csr", "core"]
caught = 0
for n, (name, old, new, what) in enumerate(MUTANTS):
    d = f"build/mut/{n}"
    os.makedirs(d, exist_ok=True)
    for f in glob.glob("rtl/core/*.sv"):
        shutil.copy(f, d)
    src = open(f"{d}/{name}").read()
    if old not in src:
        sys.exit(f"mutant {n} no longer applies: {old}")
    open(f"{d}/{name}", "w").write(src.replace(old, new, 1))
    subprocess.run(["verilator", "--cc", "--exe", "--build", "-j", "8", "-Wno-fatal", "--top-module", "rv32_core",
                    "--Mdir", f"{d}/obj", "-CFLAGS", "-O1 -std=c++17"] + [f"{d}/rv32_{f}.sv" for f in FILES] +
                   [os.path.abspath("dv/core/tb_core.cpp"), "-o", "tb"], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    hit = None
    for seed in range(1, 11):
        r = subprocess.run([f"{d}/obj/tb", "random", str(seed), "50000"], capture_output=True, text=True)
        if r.returncode:
            hit = (seed, r.stdout.split("reason=")[-1].strip())
            break
    caught += hit is not None
    print(f"{'caught' if hit else 'MISSED':7} {what:42} {f'seed {hit[0]}: {hit[1]}' if hit else ''}", flush=True)
print(f"{caught}/{len(MUTANTS)} injected bugs caught")
sys.exit(caught != len(MUTANTS))
