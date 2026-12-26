// Minimal RV32I_Zicsr instruction-set simulator used as the golden model.
// Written from the ISA manual, independently of the RTL structure: it executes
// one whole instruction per step() and knows nothing about pipelining.
#pragma once
#include <cstdint>
#include <vector>

struct Commit {
  uint32_t pc = 0, instr = 0, rd = 0, wdata = 0;
  bool trap = false, store = false, from_dut = false;
  uint32_t saddr = 0, sdata = 0, sstrb = 0;
};

class Iss {
 public:
  static constexpr uint32_t BASE = 0x80000000u;
  uint32_t pc = BASE, x[32] = {0};
  uint32_t mstatus = 0, mie = 0, mtvec = 0, mscratch = 0, mepc = 0, mcause = 0, mtval = 0;
  std::vector<uint8_t> mem;
  explicit Iss(size_t bytes) : mem(bytes) {}

  bool in_ram(uint32_t a) const { return a >= BASE && a - BASE < mem.size(); }
  uint32_t rd32(uint32_t a) const {
    a -= BASE;
    return mem[a] | mem[a + 1] << 8 | mem[a + 2] << 16 | (uint32_t)mem[a + 3] << 24;
  }
  void interrupt(uint32_t cause) { enter(0x80000000u | cause, 0); }

  // dut_value: used only for results the model cannot predict (cycle
  // counters and mip); such commits are flagged with from_dut.
  Commit step(uint32_t dut_value) {
    Commit c;
    c.pc = pc;
    uint32_t i = c.instr = rd32(pc);
    uint32_t op = i & 0x7f, rd = i >> 7 & 31, f3 = i >> 12 & 7, rs1 = i >> 15 & 31,
             rs2 = i >> 20 & 31, f7 = i >> 25;
    uint32_t a = x[rs1], b = x[rs2], next = pc + 4, res = 0;
    int32_t immi = (int32_t)i >> 20;
    int32_t imms = ((int32_t)i >> 25 << 5) | (int32_t)rd;
    int32_t immb = ((int32_t)i >> 31 << 12) | (i >> 7 & 1) << 11 | (i >> 25 & 63) << 5 | (i >> 8 & 15) << 1;
    int32_t immj = ((int32_t)i >> 31 << 20) | (i >> 12 & 255) << 12 | (i >> 20 & 1) << 11 | (i >> 21 & 1023) << 1;
    bool wr = false;
    auto trap = [&](uint32_t cause, uint32_t tval) { enter(cause, tval); c.trap = true; return c; };

    switch (op) {
      case 0x37: res = i & 0xfffff000; wr = true; break;
      case 0x17: res = pc + (i & 0xfffff000); wr = true; break;
      case 0x6f: next = pc + immj; if (next & 2) return trap(0, next); res = pc + 4; wr = true; break;
      case 0x67: if (f3) return trap(2, i);
        next = (a + immi) & ~1u; if (next & 2) return trap(0, next); res = pc + 4; wr = true; break;
      case 0x63: {
        bool t;
        switch (f3) {
          case 0: t = a == b; break;            case 1: t = a != b; break;
          case 4: t = (int32_t)a < (int32_t)b; break;
          case 5: t = (int32_t)a >= (int32_t)b; break;
          case 6: t = a < b; break;             case 7: t = a >= b; break;
          default: return trap(2, i);
        }
        if (t) { next = pc + immb; if (next & 2) return trap(0, next); }
        break;
      }
      case 0x03: {
        if (f3 == 3 || f3 > 5) return trap(2, i);
        uint32_t ad = a + immi, n = 1u << (f3 & 3);
        if (ad & (n - 1)) return trap(4, ad);
        if (!in_ram(ad)) return trap(5, ad);
        for (uint32_t k = 0; k < n; k++) res |= (uint32_t)mem[ad - BASE + k] << 8 * k;
        if (f3 == 0) res = (int32_t)(int8_t)res;
        if (f3 == 1) res = (int32_t)(int16_t)res;
        wr = true; break;
      }
      case 0x23: {
        if (f3 > 2) return trap(2, i);
        uint32_t ad = a + imms, n = 1u << f3;
        if (ad & (n - 1)) return trap(6, ad);
        if (!in_ram(ad)) return trap(7, ad);
        for (uint32_t k = 0; k < n; k++) mem[ad - BASE + k] = b >> 8 * k;
        c.store = true; c.saddr = ad & ~3u; c.sstrb = ((1u << n) - 1) << (ad & 3); c.sdata = rd32(ad & ~3u);
        break;
      }
      case 0x13: case 0x33: {
        bool reg = op == 0x33;
        uint32_t s = reg ? b : (uint32_t)immi;
        bool alt = f7 == 0x20;
        if (reg ? !(f7 == 0 || (alt && (f3 == 0 || f3 == 5)))
                : (f3 == 1 && f7) || (f3 == 5 && f7 && !alt)) return trap(2, i);
        switch (f3) {
          case 0: res = (reg && alt) ? a - s : a + s; break;
          case 1: res = a << (s & 31); break;
          case 2: res = (int32_t)a < (int32_t)s; break;
          case 3: res = a < s; break;
          case 4: res = a ^ s; break;
          case 5: res = alt ? (uint32_t)((int32_t)a >> (s & 31)) : a >> (s & 31); break;
          case 6: res = a | s; break;
          default: res = a & s;
        }
        wr = true; break;
      }
      case 0x0f: if (f3 > 1) return trap(2, i); break;
      case 0x73: {
        if (f3 == 0) {
          if (i == 0x00000073) return trap(11, 0);
          if (i == 0x00100073) return trap(3, pc);
          if (i == 0x30200073) {
            next = mepc;
            mstatus = (mstatus >> 7 & 1) << 3 | 0x80;
            break;
          }
          if (i == 0x10500073) break;
          return trap(2, i);
        }
        if ((f3 & 3) == 0) return trap(2, i);
        uint32_t n = i >> 20, src = f3 & 4 ? rs1 : a, old;
        bool wen = (f3 & 3) == 1 || rs1 != 0;
        if (!csr_read(n, old, dut_value, c.from_dut) || (wen && (n >> 10) == 3)) return trap(2, i);
        uint32_t v = (f3 & 3) == 1 ? src : (f3 & 3) == 2 ? (old | src) : (old & ~src);
        if (wen) csr_write(n, v);
        res = old; wr = true; break;
      }
      default: return trap(2, i);
    }
    if (wr && rd) { x[rd] = res; c.rd = rd; c.wdata = res; }
    pc = next;
    return c;
  }

 private:
  void enter(uint32_t cause, uint32_t tval) {
    mepc = pc; mcause = cause; mtval = tval;
    mstatus = (mstatus >> 3 & 1) << 7;
    pc = mtvec;
  }
  bool csr_read(uint32_t n, uint32_t &v, uint32_t dut, bool &from_dut) {
    switch (n) {
      case 0x300: v = mstatus | 0x1800; return true;
      case 0x301: v = 0x40000100; return true;
      case 0x304: v = mie; return true;
      case 0x305: v = mtvec; return true;
      case 0x310: case 0xf11: case 0xf12: case 0xf13: case 0xf14: v = 0; return true;
      case 0x340: v = mscratch; return true;
      case 0x341: v = mepc; return true;
      case 0x342: v = mcause; return true;
      case 0x343: v = mtval; return true;
      case 0x344: case 0xb00: case 0xb80: case 0xb02: case 0xb82:
      case 0xc00: case 0xc80: case 0xc02: case 0xc82: v = dut; from_dut = true; return true;
    }
    return false;
  }
  void csr_write(uint32_t n, uint32_t v) {
    switch (n) {
      case 0x300: mstatus = v & 0x88; break;
      case 0x304: mie = v & 0x880; break;
      case 0x305: mtvec = v & ~3u; break;
      case 0x340: mscratch = v; break;
      case 0x341: mepc = v & ~3u; break;
      case 0x342: mcause = v & 0x8000000f; break;
      case 0x343: mtval = v; break;
    }
  }
};
