// Idle-dominated workload for the clock-gating power comparison: a timer tick
// wakes the core every 2000 clocks, it does a little work and sleeps again.
#include "soc.h"
static volatile uint32_t ticks;
uint32_t trap_handler(uint32_t cause, uint32_t epc) {
  if (cause == 0x80000007u) { TIMER_STATUS = 1; ticks++; return epc; }
  return epc + 4;
}
int main(void) {
  UART_DIV = 3;
  csr_set(mie, MIE_TIMER); csr_set(mstatus, MSTATUS_MIE);
  TIMER_LOAD = 2000; TIMER_CTRL = TIMER_EN | TIMER_PERIODIC | TIMER_IRQ;
  while (ticks < 10) wfi();
  TIMER_CTRL = 0;
  uart_puts("RESULT PASS\n");
  while ((UART_STATUS & (UART_TX_EMPTY | UART_TX_BUSY)) != UART_TX_EMPTY) {}
  GPIO_OUT = 0xA5;
  return 0;
}
