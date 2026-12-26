// Bring-up firmware: exercises every block and reports over the UART pin.
#include "soc.h"

static volatile uint32_t timer_hits, gpio_hits, fault_cause, rx_count;
static volatile char rx_buf[16];

uint32_t trap_handler(uint32_t cause, uint32_t epc) {
  if (cause == 0x80000007u) { TIMER_STATUS = 1; timer_hits++; return epc; }
  if (cause == 0x8000000Bu) {
    uint32_t g = GPIO_IRQSTAT;
    if (g) { GPIO_IRQSTAT = g; gpio_hits++; }
    while (UART_STATUS & UART_RX_VALID) {
      char c = (char)UART_DATA;
      if (rx_count < sizeof rx_buf) rx_buf[rx_count] = c;
      rx_count++;
    }
    return epc;
  }
  fault_cause = cause;
  return epc + 4;                       // skip the faulting instruction
}

static void put_dec(uint32_t v) {
  char b[10]; int n = 0;
  do { uint32_t q = 0, r = v; while (r >= 10) { uint32_t s = 10, m = 1; while (s <= (r >> 1)) { s <<= 1; m <<= 1; } r -= s; q += m; }
       b[n++] = (char)('0' + r); v = q; } while (v);
  while (n) uart_putc(b[--n]);
}

static int failures;
static void check(const char *name, int ok) {
  uart_puts(ok ? "PASS " : "FAIL "); uart_puts(name); uart_putc('\n');
  failures += !ok;
}

// ---- workload used for the CPI figure: CRC-32 plus insertion sort
static uint32_t crc32(const uint8_t *p, int n) {
  uint32_t c = ~0u;
  while (n--) { c ^= *p++; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1))); }
  return ~c;
}
static void sort(int32_t *a, int n) {
  for (int i = 1; i < n; i++) { int32_t v = a[i]; int j = i; for (; j > 0 && a[j - 1] > v; j--) a[j] = a[j - 1]; a[j] = v; }
}

int main(void) {
  UART_DIV = 3;                         // fast baud so that simulation is short
  uart_puts("rv32-soc bring-up\n");

  // RAM: byte lanes and halfwords
  static volatile uint32_t w; volatile uint8_t *b = (volatile uint8_t *)&w; volatile uint16_t *h = (volatile uint16_t *)&w;
  b[0] = 0x11; b[1] = 0x22; b[2] = 0x33; b[3] = 0x44;
  int ok = (w == 0x44332211u); h[1] = 0xBEEF; ok &= (w == 0xBEEF2211u);
  check("ram byte lanes", ok);

  // timer, polled one-shot
  TIMER_PRESCALE = 0; TIMER_LOAD = 200; TIMER_CTRL = TIMER_EN;
  ok = !(TIMER_STATUS & 1); while (!(TIMER_STATUS & 1)) {}
  ok &= !(TIMER_CTRL & TIMER_EN); TIMER_STATUS = 1; ok &= !(TIMER_STATUS & 1);
  check("timer one-shot", ok);

  // timer, periodic interrupt, core asleep in between
  csr_set(mie, MIE_TIMER); csr_set(mstatus, MSTATUS_MIE);
  TIMER_LOAD = 2000; TIMER_CTRL = TIMER_EN | TIMER_PERIODIC | TIMER_IRQ;
  while (timer_hits < 5) wfi();
  TIMER_CTRL = 0; csr_clear(mie, MIE_TIMER);
  check("timer irq + wfi", timer_hits == 5);

  // GPIO: the board (or testbench) wires OUT back to IN
  GPIO_OE = 0xFF; GPIO_OUT = 0; GPIO_IRQEN = 0x01; csr_set(mie, MIE_EXT);
  GPIO_OUT = 0x5A; for (volatile int i = 0; i < 4; i++) {}
  ok = (GPIO_IN == 0x5A) && gpio_hits == 0; GPIO_OUT = 0x01; for (volatile int i = 0; i < 4; i++) {}
  check("gpio loopback + irq", ok && gpio_hits == 1);
  GPIO_IRQEN = 0;

  // bus errors must become precise access faults
  fault_cause = 0; (void)REG(0x10000100); ok = (fault_cause == 5);   // bad register: SLVERR
  fault_cause = 0; (void)REG(0x10009000); ok &= (fault_cause == 5);  // no such slave: DECERR
  fault_cause = 0; TIMER_VALUE = 1;       ok &= (fault_cause == 7);  // read-only register
  fault_cause = 0; (void)REG(0x40000000); ok &= (fault_cause == 5);  // unmapped address
  check("bus error traps", ok);

  // UART receive by interrupt: the testbench answers '?' with "PING"
  UART_IRQEN = 1; uart_puts("?\n");
  while (rx_count < 4) wfi();
  UART_IRQEN = 0;
  check("uart rx irq", rx_buf[0] == 'P' && rx_buf[1] == 'I' && rx_buf[2] == 'N' && rx_buf[3] == 'G' && rx_count == 4);
  csr_clear(mstatus, MSTATUS_MIE);

  // benchmark
  static int32_t a[64]; uint32_t s = 1;
  for (int i = 0; i < 64; i++) { s ^= s << 13; s ^= s >> 17; s ^= s << 5; a[i] = (int32_t)s; }
  uint32_t c0 = csr_read(mcycle), i0 = csr_read(minstret);
  sort(a, 64); uint32_t crc = crc32((const uint8_t *)a, sizeof a);
  uint32_t c1 = csr_read(mcycle), i1 = csr_read(minstret);
  ok = 1; for (int i = 1; i < 64; i++) ok &= a[i - 1] <= a[i];
  check("sort + crc", ok && crc != 0);
  uart_puts("cycles "); put_dec(c1 - c0); uart_puts(" instret "); put_dec(i1 - i0); uart_putc('\n');

  uart_puts(failures ? "RESULT FAIL\n" : "RESULT PASS\n");
  while ((UART_STATUS & (UART_TX_EMPTY | UART_TX_BUSY)) != UART_TX_EMPTY) {}
  GPIO_OUT = failures ? 0xE0 : 0xA5;    // end-of-test marker
  return 0;
}
