# Study guide

How to learn this project well enough to rebuild it and defend it in an
interview. Read the commits in order: core, then SoC, then verification and
DFT, then layout.

For each stage: read the files, answer the questions without looking, then do
the exercise. The exercises matter most, because interviewers change the design
and ask what happens.

## 1. Pipeline (`rtl/core/`)

Start with `rv32_core.sv`. The one idea to hold on to: **everything
architectural except the register write happens in MEM.** Bus accesses, CSR
writes, traps and interrupts all commit there. When an instruction traps, all
older instructions are done and all younger ones are still harmless, so the trap
is precise and flushing is enough.

| Mechanism | Where | What to understand |
|---|---|---|
| Forwarding | `ex_rs1`, `ex_rs2` | MEM is checked before WB because it holds the newer value |
| Load-use stall | `load_use` | A load result exists only after MEM, so one bubble is needed. CSR reads behave the same way |
| Operand capture | `mem_stall` branch of the EX register | WB keeps draining during a stall, so a value forwarded from WB must be saved |
| Branch | `ex_redirect` | Decided in EX, so two younger instructions are flushed |
| Interrupt | `take_irq` | Not taken while a bus access is in flight, because a started access cannot be undone |
| WFI | `wfi_wait`, `irq_wake` | Wakes on an enabled pending interrupt even if `mstatus.MIE` is 0 |

Questions

1. Why is x0 excluded from forwarding?
2. `lw x1, 0(x2)` followed by `add x3, x1, x1`: draw the pipeline cycle by cycle.
3. Why does JALR clear bit 0 of the target?
4. A load faults on the bus while a timer interrupt is pending. Which is taken first, and why?
5. Where is the likely critical path, and how would you shorten it?

Exercise: move the branch decision to ID. Which new stalls appear? Does CPI get
better on the benchmark in `sw/main.c`?

## 2. Core verification (`dv/core/`)

`iss.h` is a second, much simpler implementation of the instruction set.
`tb_core.cpp` runs both and compares every retired instruction: PC, destination
register, value, stores and traps. A bug shows up at the instruction that caused
it, not thousands of cycles later.

- `make core-isa` runs the official riscv-tests
- `make core-random` runs generated programs with random bus delays, bus errors and interrupts
- `make mutation` puts known bugs in the RTL and checks that the bench notices

Mutation testing answers the question "how do you know your testbench works?".
It found two real holes while this bench was being written: it did not check
that a bus request stays stable while waiting, and it did not check that a
masked interrupt stays masked. The riscv-tests found one real RTL bug: a write
to `minstret` was also being incremented.

Questions

1. The reference model and the RTL could share the same misunderstanding of the specification. What reduces that risk here?
2. How does the lockstep checker handle an interrupt, which the model cannot predict?
3. Why are random wait states on the bus important?

Exercise: delete one forwarding path yourself, run `make core-random` and find
the bug from the first mismatch only.

## 3. Bus and peripherals (`rtl/bus/`, `rtl/periph/`)

`axil_to_apb.sv` accepts the write address and write data in either order, keeps
one access of each kind, and switches between reads and writes so neither
starves.

Know by heart: a valid signal must not wait for ready; a payload must hold still
until the handshake; APB always has one SETUP cycle and at least one ACCESS cycle.

Questions

1. Why may AXI valid not depend on ready, while ready may depend on valid?
2. What is the difference between SLVERR and DECERR here?
3. What is lost by using APB for a UART? What would be lost by using it for DMA?

Exercise: add a second APB timer. List every file you had to touch.

## 4. UVM and assertions (`dv/uvm/`, `dv/sva/`)

The device under test is `periph_subsys`: the AXI4-Lite bridge and all three
peripherals. `periph_pkg.sv` holds the agent, sequences, scoreboard with a
reference model, and covergroups. `dv/sva` holds protocol rules that are bound
to the design, so they are also active when the firmware runs.

Questions

1. What do sequence, sequencer, driver and monitor each do? Why does the monitor not take data from the driver?
2. Code coverage and functional coverage: give an example of a bug that 100 % code coverage misses.
3. Why is a wrong scoreboard more dangerous than a missing one?
4. Read one assertion aloud in plain words, including `disable iff` and `|=>`.

Exercise: coverage shows one real gap. No peripheral inserts wait states, so the
bridge never sees `PREADY` low. Add a test slave that waits a random number of
cycles, and close the gap.

## 5. Clock domain crossing (`rtl/lib/async_fifo.sv`)

The SoC has one clock. It needs synchronisers only for its pins and reset. The
dual-clock FIFO is a separate library block with its own test.

Questions

1. Why Gray code? What goes wrong with binary pointers?
2. Why can `wfull` be high when a slot is already free? Why is that safe?
3. RTL simulation does not model metastability. What does this test prove, and what does it not?
4. Why is reset asserted asynchronously but released synchronously (`reset_sync.sv`)?

## 6. Low power (`rtl/lib/clkgate.sv`)

When the core executes WFI, its clock stops until an interrupt arrives. The
latch in the gate only passes a new enable while the clock is low, which is why
there are no glitches.

`make power` compares the same program with gating on and gating defeated.

Questions

1. Why is an AND gate alone not a safe clock gate?
2. Which part of the power does clock gating reduce, and which part not?
3. Power gating would save more. What extra cells and control would it need?

## 7. Synthesis and timing (`flow/synth.tcl`, `flow/pnr/`)

Read `soc_core.sdc` line by line and be able to say why each constraint exists.

Questions

1. Write the setup and hold equations. Why does a slower clock never fix a hold violation?
2. What is the difference between slack before and after clock tree synthesis?
3. Which corner is worst for setup, and which for hold?
4. What does `set_case_analysis 0 test_mode` do, and what would be missed without a second, test-mode run?

Exercise: take the worst path of the layout report, find it in the RTL and
propose one change. Then run the flow again and see if you were right.

## 8. Design for test (`dft/`)

1. `flow/scan_map.v` replaces ordinary flops with scan flops
2. `stitch.py` connects them into 8 chains
3. `atpg.cpp` simulates stuck-at faults with random patterns, then asks a SAT solver for a pattern for each remaining fault, or a proof that there is none
4. `scan_sim.py` shifts patterns through the real scan pins of the netlist

Questions

1. What are controllability and observability? How does scan improve both?
2. What is the difference between fault coverage and test efficiency?
3. Why does the clock gate need a test enable, and the reset a bypass?
4. Stuck-at patterns do not find slow transistors. Which fault model does?

Exercise: tie the clock gate's test enable to 0 and explain what breaks.

## What this project does not show

Say so before the interviewer finds it.

- The RAM is outside the synthesised block, so there is no SRAM macro in the layout
- The fault simulator covers the logic between the scan flops. Faults on clock, reset and scan-enable pins are not in the count
- Nothing here has run on a physical FPGA or been manufactured
- The tools are open source. Company flows use Design Compiler or Fusion Compiler, Innovus or ICC2, PrimeTime, Tessent, VCS or Xcelium. The ideas carry over, the commands do not
- No caches, branch prediction, virtual memory or multiple clock domains in the SoC
- No analog design
