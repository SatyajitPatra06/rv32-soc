// Register map and small drivers for the SoC peripherals.
#pragma once
#include <stdint.h>
#define REG(a) (*(volatile uint32_t *)(a))

#define TIMER_CTRL     REG(0x10000000)
#define TIMER_LOAD     REG(0x10000004)
#define TIMER_VALUE    REG(0x10000008)
#define TIMER_STATUS   REG(0x1000000C)
#define TIMER_PRESCALE REG(0x10000010)
#define TIMER_EN       1u
#define TIMER_PERIODIC 2u
#define TIMER_IRQ      4u

#define UART_DATA      REG(0x10001000)
#define UART_STATUS    REG(0x10001004)
#define UART_DIV       REG(0x10001008)
#define UART_IRQEN     REG(0x1000100C)
#define UART_TX_EMPTY  1u
#define UART_TX_FULL   2u
#define UART_RX_VALID  4u
#define UART_TX_BUSY   16u

#define GPIO_OUT       REG(0x10002000)
#define GPIO_OE        REG(0x10002004)
#define GPIO_IN        REG(0x10002008)
#define GPIO_IRQEN     REG(0x1000200C)
#define GPIO_IRQSTAT   REG(0x10002010)

#define csr_read(r)     ({ uint32_t v_; __asm__ volatile("csrr %0, " #r : "=r"(v_)); v_; })
#define csr_write(r, v) __asm__ volatile("csrw " #r ", %0" :: "r"((uint32_t)(v)))
#define csr_set(r, v)   __asm__ volatile("csrs " #r ", %0" :: "r"((uint32_t)(v)))
#define csr_clear(r, v) __asm__ volatile("csrc " #r ", %0" :: "r"((uint32_t)(v)))
#define MIE_TIMER 0x80u
#define MIE_EXT   0x800u
#define MSTATUS_MIE 8u
static inline void wfi(void) { __asm__ volatile("wfi"); }

static inline void uart_putc(char c) {
  while (UART_STATUS & UART_TX_FULL) {}
  UART_DATA = (uint8_t)c;
}
static inline void uart_puts(const char *s) { while (*s) uart_putc(*s++); }
