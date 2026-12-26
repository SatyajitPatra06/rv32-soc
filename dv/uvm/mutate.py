#!/usr/bin/env python3
"""Mutation test for the UVM bench: every injected peripheral bug must be caught."""
import os, shutil, subprocess, sys

MUTANTS = [
    ("rtl/periph/apb_timer.sv", "(value <= 32'd1)", "(value == 32'd0)", "timer period off by one"),
    ("rtl/periph/apb_timer.sv", "if (!ctrl[1]) ctrl[0] <= 1'b0;", "", "one-shot never stops"),
    ("rtl/periph/apb_timer.sv", "expired && ctrl[2]", "expired", "timer irq ignores its mask"),
    ("rtl/bus/axil_to_apb.sv", "if (bvalid && bready) bvalid <= 1'b0;", "bvalid <= 1'b0;", "BVALID dropped before BREADY"),
    ("rtl/bus/axil_to_apb.sv", "bresp <= DECERR;", "bresp <= SLVERR;", "wrong response for unmapped write"),
    ("rtl/bus/axil_to_apb.sv", "pstrb  <= go_w ? strb_q : 4'b0;", "pstrb  <= strb_q;", "PSTRB active on reads"),
    ("rtl/periph/apb_uart.sv", "if (rx_done && rx_full)", "if (1'b0)", "overrun never reported"),
    ("rtl/periph/apb_uart.sv", ".push(rx_done && !rx_ferr)", ".push(rx_done)", "bad frames reach the FIFO"),
    ("rtl/periph/apb_gpio.sv", "in_s & ~in_d & irqen", "in_s & irqen", "GPIO irq is level, not edge"),
    ("rtl/lib/sync_fifo.sv", "(wptr[AW] != rptr[AW]) &&", "", "FIFO full and empty confused"),
]
base = subprocess.run(["make", "-n", "-W", "dv/uvm/tb_top.sv", "build/uvm/obj/tb_uvm"], capture_output=True, text=True).stdout
caught = 0
for n, (path, old, new, what) in enumerate(MUTANTS):
    d = f"build/umut/{n}"
    shutil.copytree("rtl", f"{d}/rtl", dirs_exist_ok=True)
    src = open(path).read()
    if old not in src:
        sys.exit(f"mutant {n} no longer applies: {old}")
    open(f"{d}/{path}", "w").write(src.replace(old, new, 1))
    cmd = base.replace(" rtl/", f" {d}/rtl/").replace("build/uvm", d)
    subprocess.run(["bash", "-c", cmd], check=True, stdout=subprocess.DEVNULL)
    r = subprocess.run(["dv/uvm/run_uvm.sh"], capture_output=True, text=True,
                       env={**os.environ, "BIN": f"{d}/obj/tb_uvm", "OUT": d, "SEEDS": "2"})
    hit = r.returncode != 0
    caught += hit
    why = next((l.strip() for l in r.stdout.splitlines() if "UVM_ERROR" in l or "%Error" in l), "")
    print(f"{'caught' if hit else 'MISSED':7} {what:36} {why.split(': ', 1)[-1][:90]}", flush=True)
print(f"{caught}/{len(MUTANTS)} injected bugs caught")
sys.exit(caught != len(MUTANTS))
