# rv32-soc

A small RISC-V system-on-chip taken from RTL to GDSII with open-source tools: a
five-stage RV32I core, an AXI4-Lite to APB bus, a timer, UART and GPIO.

[![verify](https://github.com/SatyajitPatra06/rv32-soc/actions/workflows/verify.yml/badge.svg)](https://github.com/SatyajitPatra06/rv32-soc/actions/workflows/verify.yml)

This is a reference implementation for study. The UART transmitter, receiver
and baud generator come from
[SatyajitPatra06/UART](https://github.com/SatyajitPatra06/UART). To learn from
it, start with [docs/STUDY.md](docs/STUDY.md).

```
            +------------------- soc_core (synthesised, laid out) ------------------+
 RAM  <---->| rv32_core            axil_master --AXI4-Lite--> axil_to_apb --APB4--+ |
 64 KiB     | IF ID EX MEM WB          ^                                          | |
 (outside)  |   |                      |                      timer  UART  GPIO <-+ |
            |   +---- data bus --------+                        |     |     |       |
            | clkgate <- WFI           <------- interrupts -----+-----+-----+       |
            +-----------------------------------------------------------------------+
```

| Address | Block |
|---|---|
| `0x8000_0000` | RAM, 64 KiB, instructions and data |
| `0x1000_0000` | Timer: one-shot or periodic, interrupt |
| `0x1000_1000` | UART: 8N1, FIFOs, error flags, interrupts |
| `0x1000_2000` | GPIO: 8 pins, direction, edge interrupts |

## Results

Measured with the `make` targets below and the GitHub workflows.

| Check | Result |
|---|---|
| Official riscv-tests | 56 passed, 0 failed, 3 not applicable |
| Random programs in lockstep with a C++ model | 100 seeds, 5 million instructions, 0 mismatches |
| Injected core bugs caught by the bench | 12 of 12 |
| Injected peripheral bugs caught by the UVM bench | 10 of 10 |
| UVM bus functional coverage | 99.7 % (`random_test`, seed 1) |
| Line and branch coverage, all simulations merged | 98.2 % (428 of 436 points) |
| Firmware self-test | passes on the RTL and on the mapped netlist |
| Benchmark CPI (sort and CRC) | 1.39 |
| Stuck-at fault coverage | 99.94 % of 86,764 faults, the other 49 proved untestable |
| Scan pattern replay | 200 patterns through the scan pins, 0 mismatches |
| SKY130 synthesis | 13,431 cells, 0.122 mm² |
| SKY130 layout, 20 ns clock | 0 DRC, LVS and antenna errors. Setup and hold met in the typical corner |
| Slow corner (100 °C, 1.60 V) | **Not closed**: RAM interface paths miss setup by up to 2.4 ns. Register-to-register paths pass |
| ECP5-85F build | 4,576 LUTs, 1,375 flip-flops, 50.3 MHz after routing (target 25 MHz) |

Six of the 8 uncovered points are `default` branches that no legal state
reaches, and one is the RAM built without an init file. The last one is
a real gap: no peripheral here inserts APB wait states, so the bridge's
`PREADY` low path is not tested.

## Run it

Needs Verilator 5.054 or newer, Yosys, z3, Python 3, Perl and a RISC-V GCC.
The first run fetches riscv-tests, the UVM library and the SKY130 timing library
into `third_party/`.

```bash
make test            # core, SoC, UVM and FIFO simulations
make mutation        # inject core bugs, check the bench notices
make uvm-mutation    # the same for the peripherals (slow)
make coverage        # merged line and branch coverage
make syn gls         # synthesis, then boot the firmware on the netlist
make dft             # scan insertion, test patterns, replay
make fpga            # ECP5 bitstream, needs nextpnr-ecp5
make power           # needs OpenSTA
```

The compiler prefix can be changed: `make soc CROSS=riscv64-unknown-elf-`.
Layout runs in the `layout` workflow with LibreLane and Docker, see
[.github/workflows/layout.yml](.github/workflows/layout.yml).

## Where things are

| Folder | Contents |
|---|---|
| `rtl/` | Core, bus, peripherals, SoC, library blocks |
| `sw/` | Startup code, self-test firmware, idle workload |
| `dv/core/` | Reference model, lockstep bench, random program generator |
| `dv/uvm/`, `dv/sva/` | UVM bench and protocol assertions |
| `dft/` | Liberty reader, scan stitching, fault simulator and pattern generator |
| `flow/` | Synthesis, layout, FPGA, power and report scripts |

## Limits

- The RAM is outside the laid-out block. The layout has no SRAM macro
- Not run on a physical FPGA board and not manufactured
- Fault coverage counts the logic between scan flops, not faults on the clock,
  reset and scan-enable pins. The scan netlist is separate from the laid-out one
- Machine mode only. No caches, branch prediction, compressed instructions or multiply
- The dual-clock FIFO is a library block with its own test. The SoC has one clock

## Licence

MIT, see [LICENSE](LICENSE).
