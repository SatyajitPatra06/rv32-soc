// System testbench: boots real firmware and talks to the chip only through
// its pins. The UART is decoded and driven bit by bit.
#include <cstdio>
#include <cstdlib>
#include <string>
#include "Vsoc_top.h"
#include "verilated.h"
#include "verilated_cov.h"
#if VM_TRACE_SAIF
#include "verilated_saif_c.h"
typedef VerilatedSaifC Tracer;
#elif VM_TRACE
#include "verilated_vcd_c.h"
typedef VerilatedVcdC Tracer;
#endif

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  auto *d = new Vsoc_top;
  const int BIT = 16 * 3;                     // firmware sets DIV = 3
#if VM_TRACE
  Verilated::traceEverOn(true);
  const char *tf = getenv("SAIF_FILE");
  auto *t = new Tracer; d->trace(t, 99); t->open(tf ? tf : "build/soc.vcd");
#endif
  uint64_t cyc = 0, asleep = 0; std::string line, all, reply;
  int rx_state = -1, rx_cnt = 0, rx_shift = 0, tx_bit = -1, tx_cnt = 0; uint8_t tx_byte = 0;
  d->clk = 0; d->arst_n = 0; d->uart_rx = 1; d->gpio_in = 0; d->eval();
  bool done = false;
  while (!done && cyc < 2000000) {
    if (cyc == 5) d->arst_n = 1;
    // drive the serial input
    if (tx_bit < 0 && !reply.empty()) { tx_byte = reply[0]; reply.erase(0, 1); tx_bit = 0; tx_cnt = 0; }
    if (tx_bit >= 0) {
      d->uart_rx = tx_bit == 0 ? 0 : tx_bit == 9 ? 1 : tx_byte >> (tx_bit - 1) & 1;
      if (++tx_cnt == BIT) { tx_cnt = 0; if (++tx_bit == 10) tx_bit = -1; }
    }
    d->gpio_in = d->gpio_out & d->gpio_oe;    // board loopback
    d->clk = 1; d->eval();
#if VM_TRACE
    t->dump(20000 * cyc + 10000);           // 50 MHz in ps
#endif
    d->clk = 0; d->eval();
#if VM_TRACE
    t->dump(20000 * cyc + 20000);
#endif
    cyc++; asleep += d->core_sleep;
    // decode the serial output
    if (rx_state < 0) { if (!d->uart_tx && cyc > 10) { rx_state = 0; rx_cnt = BIT + BIT / 2; rx_shift = 0; } }
    else if (--rx_cnt == 0) {
      if (rx_state == 8) {
        if (!d->uart_tx) { printf("framing error on uart_tx\n"); return 1; }
        char c = (char)rx_shift; rx_state = -1;
        if (c == '\n') { printf("  uart> %s\n", line.c_str()); if (line == "?") reply = "PING"; all += line + "\n"; line.clear(); }
        else line += c;
      } else { rx_shift |= d->uart_tx << rx_state; rx_state++; rx_cnt = BIT; }
    }
    if (d->gpio_out == 0xA5 || d->gpio_out == 0xE0) done = true;
  }
  bool ok = done && d->gpio_out == 0xA5 && all.find("RESULT PASS") != std::string::npos;
  printf("%s soc: %llu cycles, core clock gated for %.1f%% of them\n", ok ? "PASS" : "FAIL",
         (unsigned long long)cyc, 100.0 * asleep / cyc);
#if VM_TRACE
  t->close();
#endif
#if VM_COVERAGE
  if (const char *f = getenv("COV_FILE")) VerilatedCov::write(f);
#endif
  delete d;
  return ok ? 0 : 1;
}
