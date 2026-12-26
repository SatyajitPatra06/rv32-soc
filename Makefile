SHELL     := /bin/bash
CROSS     ?= riscv64-elf-
VERILATOR ?= verilator
JOBS      ?= 8
SEEDS     ?= 50
INSTRS    ?= 50000
RISCV_TESTS ?= third_party/riscv-tests
# pinned so that results are reproducible
RISCV_TESTS_REV := d11abcf43810c3f3abcb3e033d4b7de165cd07e7

CORE_RTL := rtl/core/rv32_pkg.sv $(addprefix rtl/core/rv32_,alu.sv regfile.sv decoder.sv csr.sv core.sv)
SOC_RTL  := flow/lint.vlt $(shell cat rtl/soc.f)
TOP_RTL  := $(SOC_RTL) rtl/soc/tcm_ram.sv rtl/soc/soc_top.sv
COV      := --coverage-line --coverage-toggle
VWARN    := -Wall -Wno-DECLFILENAME -Wno-UNUSEDPARAM

.PHONY: all lint test core-random core-isa mutation soc fw uvm uvm-build uvm-mutation cdc syn gls dft coverage fpga power-saif power
all: lint test

lint:
	$(VERILATOR) --lint-only $(VWARN) $(TOP_RTL) --top-module soc_top
	$(VERILATOR) --lint-only $(VWARN) rtl/lib/async_fifo.sv

build/core/tb_core: $(CORE_RTL) dv/core/tb_core.cpp dv/core/iss.h
	@mkdir -p build/core
	$(VERILATOR) --cc --exe --build -j $(JOBS) -O3 $(COV) -Wall --top-module rv32_core \
	  --Mdir build/core -CFLAGS "-O2 -std=c++17" $(CORE_RTL) $(CURDIR)/dv/core/tb_core.cpp -o tb_core > build/core.log 2>&1 \
	  || { tail -40 build/core.log; exit 1; }

core-random: build/core/tb_core
	@mkdir -p build/cov; for s in $$(seq 1 $(SEEDS)); do \
	  COV_FILE=build/cov/rand_$$s.dat ./build/core/tb_core random $$s $(INSTRS); done > build/core-random.log; perl dv/core/summary.pl build/core-random.log

$(RISCV_TESTS)/isa/Makefile:
	git clone -q https://github.com/riscv-software-src/riscv-tests.git $(RISCV_TESTS)
	cd $(RISCV_TESTS) && git checkout -q $(RISCV_TESTS_REV) && git submodule update -q --init env

core-isa: build/core/tb_core $(RISCV_TESTS)/isa/Makefile
	RISCV_TESTS=$(RISCV_TESTS) CROSS=$(CROSS) dv/core/run_isa.sh

mutation:
	python3 dv/core/mutate.py

# ---------------------------------------------------------------- firmware and SoC
build/fw.hex: sw/crt0.S sw/main.c sw/soc.h sw/link.ld flow/bin2hex.py
	@mkdir -p build
	$(CROSS)gcc -march=rv32i_zicsr -mabi=ilp32 -Os -Wall -Wextra -ffreestanding -nostdlib -Wl,--no-warn-rwx-segments \
	  -T sw/link.ld sw/crt0.S sw/main.c -lgcc -o build/fw.elf
	$(CROSS)objcopy -O binary build/fw.elf build/fw.bin
	$(CROSS)size build/fw.elf
	python3 flow/bin2hex.py build/fw.bin build/fw.hex
fw: build/fw.hex

soc: build/fw.hex
	@mkdir -p build/soc build/cov
	$(VERILATOR) --cc --exe --build --assert -j $(JOBS) -O3 $(COV) $(VWARN) $(TRACE) --top-module soc_top \
	  -GINIT_FILE='"build/fw.hex"' --Mdir build/soc -CFLAGS "-O2 -std=c++17" $(TOP_RTL) $(SVA) \
	  $(CURDIR)/dv/soc/tb_soc.cpp -o tb_soc > build/soc.log 2>&1 || { tail -40 build/soc.log; exit 1; }
	COV_FILE=build/cov/soc.dat ./build/soc/tb_soc

# ---------------------------------------------------------------- UVM (peripheral subsystem)
UVM_HOME ?= third_party/uvm-core
UVM_REV  := 78c06547a2a0a29b3dc9dcafae62b75b2ff61544
PER_RTL  := flow/lint.vlt $(filter rtl/lib/sync_fifo.sv rtl/bus/axil_to_apb.sv rtl/periph/% rtl/soc/periph_subsys.sv,$(shell cat rtl/soc.f))
SVA      := dv/sva/axil_sva.sv dv/sva/apb_sva.sv dv/sva/bind.sv
UVM_SEEDS ?= 5

$(UVM_HOME)/src/uvm_pkg.sv:
	git clone -q https://github.com/accellera-official/uvm-core.git $(UVM_HOME)
	cd $(UVM_HOME) && git checkout -q $(UVM_REV)

build/uvm/obj/tb_uvm: $(UVM_HOME)/src/uvm_pkg.sv $(PER_RTL) $(SVA) $(wildcard dv/uvm/*.sv)
	@mkdir -p build/uvm
	$(VERILATOR) --binary --timing --assert --coverage -j $(JOBS) -Wno-fatal -Wno-lint -Wno-style --timescale 1ns/1ns \
	  --top-module tb_top +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv $(PER_RTL) $(SVA) \
	  dv/uvm/dut_ifs.sv dv/uvm/periph_pkg.sv dv/uvm/tb_top.sv --Mdir build/uvm/obj -CFLAGS -O1 -o tb_uvm \
	  > build/uvm/build.log 2>&1 || { grep -A5 '%Error' build/uvm/build.log; exit 1; }
uvm-build: build/uvm/obj/tb_uvm

uvm: uvm-build
	SEEDS=$(UVM_SEEDS) dv/uvm/run_uvm.sh

uvm-mutation:
	python3 dv/uvm/mutate.py

cdc:
	@mkdir -p build/cdc
	$(VERILATOR) --binary --timing --assert -j $(JOBS) $(VWARN) -Wno-fatal --timescale 1ps/1ps --top-module tb_async_fifo \
	  rtl/lib/async_fifo.sv dv/lib/tb_async_fifo.sv --Mdir build/cdc -o tb_cdc > build/cdc.log 2>&1 || { tail -30 build/cdc.log; exit 1; }
	./build/cdc/tb_cdc | grep -E 'PASS|FAIL|rror'

# ---------------------------------------------------------------- synthesis, gate-level simulation, DFT
LIB ?= third_party/sky130/tt.lib
$(LIB):
	@mkdir -p $(dir $(LIB))
	curl -sSfL -o $(LIB) https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/master/flow/platforms/sky130hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib

RTL_FILES := $(shell cat rtl/soc.f)
GSIM := -Wno-fatal -Wno-lint -Wno-style

build/syn/soc_core.v: $(RTL_FILES) flow/synth.tcl $(LIB)
	LIB=$(LIB) OUT=build/syn SCAN=0 yosys -q -c flow/synth.tcl
build/syn_scan/soc_core.json: $(RTL_FILES) flow/synth.tcl flow/scan_map.v $(LIB)
	LIB=$(LIB) OUT=build/syn_scan SCAN=1 yosys -q -c flow/synth.tcl
syn: build/syn/soc_core.v
	@grep -E 'cells$$|Chip area|sequential' build/syn/stat.txt

# the firmware must also boot on the mapped netlist
gls: build/syn/soc_core.v build/fw.hex
	python3 dft/liberty.py $(LIB) build/syn/soc_core.json build/syn/models.v
	$(VERILATOR) --cc --exe --build -j $(JOBS) -O3 $(GSIM) --top-module soc_top -GINIT_FILE='"build/fw.hex"' \
	  --Mdir build/gls -CFLAGS "-O2 -std=c++17" build/syn/models.v build/syn/soc_core.v rtl/soc/tcm_ram.sv rtl/soc/soc_top.sv \
	  $(CURDIR)/dv/soc/tb_soc.cpp -o tb_gls > build/gls.log 2>&1 || { tail -20 build/gls.log; exit 1; }
	./build/gls/tb_gls | sed 's/^PASS soc/PASS gate-level soc/' | tee build/gls.out | tail -2; grep -q '^PASS' build/gls.out

# switching activity of an idle-dominated workload, with and without the clock gate
power-saif: build/syn/soc_core.v
	@mkdir -p build/power
	$(CROSS)gcc -march=rv32i_zicsr -mabi=ilp32 -Os -Wall -ffreestanding -nostdlib -Wl,--no-warn-rwx-segments \
	  -T sw/link.ld sw/crt0.S sw/idle.c -lgcc -o build/power/idle.elf
	$(CROSS)objcopy -O binary build/power/idle.elf build/power/idle.bin
	python3 flow/bin2hex.py build/power/idle.bin build/power/idle.hex
	python3 dft/liberty.py $(LIB) build/syn/soc_core.json build/syn/models.v
	for g in 0 1; do $(VERILATOR) --cc --exe --build -j $(JOBS) -O3 --trace-saif --trace-underscore $(GSIM) --top-module soc_top \
	  -GINIT_FILE='"build/power/idle.hex"' -GTEST_MODE=$$g --Mdir build/power/obj$$g -CFLAGS "-O0 -std=c++17" \
	  build/syn/models.v build/syn/soc_core.v rtl/soc/tcm_ram.sv rtl/soc/soc_top.sv $(CURDIR)/dv/soc/tb_soc.cpp -o tb \
	  > build/power/build$$g.log 2>&1 || { tail -20 build/power/build$$g.log; exit 1; }; \
	  SAIF_FILE=build/power/$$([ $$g = 0 ] && echo gated || echo ungated).saif ./build/power/obj$$g/tb | tail -1; done

power: power-saif
	for g in ungated:1 gated:0; do echo "== $${g%:*}"; LIB=$(LIB) TEST_MODE=$${g#*:} SAIF=build/power/$${g%:*}.saif sta -exit -no_splash flow/power.tcl; done

fpga: build/fw.hex
	@mkdir -p build/fpga
	yosys -q -c flow/fpga/synth_ecp5.tcl
	nextpnr-ecp5 --85k --package CABGA381 --json build/fpga/soc.json --lpf flow/fpga/ulx3s.lpf \
	  --textcfg build/fpga/soc.config --report build/fpga/report.json 2> build/fpga/pnr.log || { tail -20 build/fpga/pnr.log; exit 1; }
	ecppack build/fpga/soc.config build/fpga/soc.bit
	@grep -E 'Max frequency|TRELLIS_COMB:|TRELLIS_FF:|DP16KD:' build/fpga/pnr.log | tail -4

CHAINS ?= 8
WORDS  ?= 1024
dft: build/syn_scan/soc_core.json
	@mkdir -p build/dft
	python3 dft/stitch.py $< build/dft/scan.json $(CHAINS)
	python3 dft/export.py $(LIB) build/dft/scan.json build/dft/net.txt
	c++ -O3 -std=c++17 -pthread -o build/dft/atpg dft/atpg.cpp
	set -o pipefail; build/dft/atpg build/dft/net.txt build/dft/patterns.txt $(WORDS) $(JOBS) | tee build/dft/report.txt
	yosys -q -p "read_json build/dft/scan.json; write_verilog -noattr -noexpr build/dft/scan.v"
	python3 dft/scan_sim.py $(LIB) build/dft/scan.json build/dft/patterns.txt 200 build/dft
	$(VERILATOR) --binary --timing -j $(JOBS) -O3 $(GSIM) --timescale 1ns/1ns --top-module tb_scan \
	  build/dft/models.v build/dft/scan.v build/dft/tb_scan.v --Mdir build/dft/obj -o tb > build/dft/tb.log 2>&1
	./build/dft/obj/tb | tee build/dft/replay.txt | grep -E 'PASS|FAIL'; grep -q '^PASS' build/dft/replay.txt

# merged RTL code coverage over every simulation (UVM library excluded)
coverage:
	perl flow/coverage.pl build/cov/*.dat build/uvm/*.dat | tee build/coverage.txt

test: core-isa core-random soc uvm cdc
