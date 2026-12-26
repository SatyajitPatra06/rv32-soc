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
COV      := --coverage-line --coverage-toggle

.PHONY: all lint test core-random core-isa
all: lint test

lint:
	$(VERILATOR) --lint-only -Wall $(CORE_RTL) --top-module rv32_core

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

test: core-isa core-random
