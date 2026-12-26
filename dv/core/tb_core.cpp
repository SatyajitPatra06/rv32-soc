// Lockstep testbench for rv32_core.
//   tb_core elf-bin <file.bin> <tohost-hex>   run a riscv-tests binary
//   tb_core random <seed> <instructions>      constrained-random program
// Every retired instruction, trap, interrupt and store is compared with the ISS.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <random>
#include "Vrv32_core.h"
#include "iss.h"
#include "verilated.h"
#include "verilated_cov.h"

static const size_t RAM = 64 * 1024;
static std::mt19937 rng;
static uint32_t rnd(uint32_t n) { return rng() % n; }

// ---------------------------------------------------------------- generator
static uint32_t R(uint32_t f7, uint32_t b, uint32_t a, uint32_t f3, uint32_t d, uint32_t op) {
  return f7 << 25 | b << 20 | a << 15 | f3 << 12 | d << 7 | op;
}
static uint32_t I(int32_t imm, uint32_t a, uint32_t f3, uint32_t d, uint32_t op) {
  return (uint32_t)(imm & 0xfff) << 20 | a << 15 | f3 << 12 | d << 7 | op;
}
static uint32_t S(int32_t imm, uint32_t b, uint32_t a, uint32_t f3) {
  return (uint32_t)(imm >> 5 & 127) << 25 | b << 20 | a << 15 | f3 << 12 | (uint32_t)(imm & 31) << 7 | 0x23;
}
static uint32_t B(int32_t o, uint32_t b, uint32_t a, uint32_t f3) {
  return (uint32_t)(o >> 12 & 1) << 31 | (uint32_t)(o >> 5 & 63) << 25 | b << 20 | a << 15 | f3 << 12 |
         (uint32_t)(o >> 1 & 15) << 8 | (uint32_t)(o >> 11 & 1) << 7 | 0x63;
}
static uint32_t J(int32_t o, uint32_t d) {
  return (uint32_t)(o >> 20 & 1) << 31 | (uint32_t)(o >> 1 & 1023) << 21 | (uint32_t)(o >> 11 & 1) << 20 |
         (uint32_t)(o >> 12 & 255) << 12 | d << 7 | 0x6f;
}
// x28 = loop counter, x29 = data pointer, x30 = jump scratch, x31 = trap handler scratch.
// Few registers are used so that dependences between neighbours are common.
static uint32_t src() { return rnd(4) ? rnd(8) : rnd(32); }
static uint32_t dst() { return rnd(5) ? rnd(8) : rnd(28); }

static void generate(std::vector<uint8_t> &m) {
  std::vector<uint32_t> p;
  auto li = [&](uint32_t d, uint32_t v) {
    p.push_back(((v + 0x800) & 0xfffff000) | d << 7 | 0x37);
    p.push_back(I(v & 0xfff, d, 0, d, 0x13));
  };
  // reset vector jumps over the trap handler
  p.push_back(J(0x40, 0));
  p.push_back(I(0x342, 0, 2, 31, 0x73));   // handler: csrr x31, mcause
  p.push_back(B(16, 0, 31, 4));            //          bltz x31, out
  p.push_back(I(0x341, 0, 2, 31, 0x73));   //          csrr x31, mepc
  p.push_back(I(4, 31, 0, 31, 0x13));      //          addi x31, x31, 4
  p.push_back(I(0x341, 31, 1, 0, 0x73));   //          csrw mepc, x31
  p.push_back(0x30200073);                 // out:     mret
  while (p.size() < 16) p.push_back(0x13);
  for (int r = 1; r < 32; r++) li(r, rnd(3) ? rng() : (rnd(2) ? 0x7fffffff + rnd(3) : rnd(4) - 2));
  li(31, Iss::BASE + 4);
  p.push_back(I(0x305, 31, 1, 0, 0x73));
  li(31, 0x880);
  p.push_back(I(0x304, 31, 1, 0, 0x73));
  li(29, Iss::BASE + RAM / 2 + 2048);
  li(30, Iss::BASE + 0x200);
  li(28, 0);                               // a jump may skip a loop's init
  while (p.size() < 128) p.push_back(0x13);
  p.push_back(I(0x300, 8, 6, 0, 0x73));    // csrsi mstatus, MIE
  size_t loop_top = 0, loop_end = 0;
  std::vector<std::pair<size_t, int32_t>> fwd;   // forward transfers: index, byte offset
  std::vector<size_t> no_land;                   // instructions a jump must not land on
  while (p.size() < 6000) {
    if (loop_end && p.size() >= loop_end) {
      // bgtz exits for zero and negative counts, so a jump into the middle of
      // a loop can never spin forever.
      p.push_back(I(-1, 28, 0, 28, 0x13));
      no_land.push_back(p.size());
      p.push_back(B(-4 * (int32_t)(p.size() - loop_top), 28, 0, 4));
      loop_end = 0;
    }
    uint32_t k = rnd(100), f3 = rnd(8);
    if (k < 24) {
      p.push_back(R((f3 == 0 || f3 == 5) && rnd(2) ? 32 : 0, src(), src(), f3, dst(), 0x33));
    } else if (k < 44) {
      int32_t imm = (int32_t)rnd(4096);
      if (f3 == 1) imm &= 31;
      if (f3 == 5) imm = (imm & 31) | (rnd(2) ? 0x400 : 0);
      p.push_back(I(imm, src(), f3, dst(), 0x13));
    } else if (k < 48) {
      p.push_back((rng() & 0xfffff000) | dst() << 7 | (rnd(2) ? 0x37 : 0x17));
    } else if (k < 62) {                    // loads, mostly aligned
      static const uint32_t lf[] = {0, 1, 2, 4, 5};
      uint32_t f = lf[rnd(5)];
      int32_t o = (int32_t)rnd(128) - 64;
      if (rnd(12)) o &= ~((1 << (f & 3)) - 1);
      p.push_back(I(o, 29, f, dst(), 0x03));
    } else if (k < 74) {
      uint32_t f = rnd(3);
      int32_t o = (int32_t)rnd(128) - 64;
      if (rnd(12)) o &= ~((1 << f) - 1);
      p.push_back(S(o, src(), 29, f));
    } else if (k < 77 && !loop_end) {       // open a bounded loop (never nested)
      p.push_back(I(1 + rnd(4), 0, 0, 28, 0x13));
      loop_top = p.size(); loop_end = p.size() + 2 + rnd(12);
    } else if (k < 84) {                    // forward branches
      static const uint32_t bf[] = {0, 1, 4, 5, 6, 7};
      int32_t o = 4 * (1 + (int32_t)rnd(6));
      if (!rnd(25)) o += 2;                 // misaligned target
      fwd.push_back({p.size(), o});
      p.push_back(B(o, src(), src(), bf[rnd(6)]));
    } else if (k < 87) {
      int32_t o = 4 * (1 + (int32_t)rnd(8)) + (rnd(25) ? 0 : 2);
      fwd.push_back({p.size(), o});
      p.push_back(J(o, dst()));
    } else if (k < 90) {
      p.push_back(30 << 7 | 0x17);          // auipc x30, 0
      int32_t o = 4 * (2 + (int32_t)rnd(6));
      fwd.push_back({p.size() - 1, o}); no_land.push_back(p.size());
      p.push_back(I(o + rnd(2), 30, 0, dst(), 0x67));     // odd target: bit 0 must be cleared
    } else if (k < 95) {                    // CSRs
      static const uint32_t cs[] = {0x340, 0x340, 0x343, 0x341, 0x342, 0xb02, 0xb00, 0x344, 0x301, 0xf14, 0x7c0, 0x300};
      uint32_t n = cs[rnd(12)], f = 1 + rnd(7);
      if (n == 0x300) p.push_back(I(n, 8, rnd(3) ? 6 : 7, dst(), 0x73));   // set or clear MIE
      else p.push_back(I(n, src(), f == 4 ? 2 : f, dst(), 0x73));
    } else if (k < 97) {
      p.push_back(rnd(2) ? 0x00000073 : 0x00100073);
    } else if (k < 98) {
      p.push_back(rnd(2) ? 0x0000100f : 0x0ff0000f);   // fence.i / fence
    } else if (k < 99) {
      p.push_back(rng() & ~3u);             // compressed encodings are illegal here
    } else {
      p.push_back(I(0, 0, 2, dst(), 0x03)); // load from address 0: access fault
    }
  }
  // Landing on a JALR would use a stale x30, and landing on a loop's closing
  // branch would skip its decrement; either one could spin forever.
  for (auto &f : fwd) {
    size_t t = f.first + (f.second >> 2);
    for (size_t j : no_land) if (t == j) { p[f.first] = 0x13; if (p[f.first + 1] % 128 == 0x67) p[f.first + 1] = 0x13; }
  }
  while (p.size() < 6040) p.push_back(0x13);     // landing zone for the last jumps
  p.push_back(J(-(int32_t)(p.size() - 129) * 4, 0));
  for (size_t i = 0; i < p.size(); i++) memcpy(&m[4 * i], &p[i], 4);
  for (size_t i = RAM / 2; i < RAM; i++) m[i] = rng();
}

// ---------------------------------------------------------------- main
int main(int argc, char **argv) {
  if (argc < 4) { fprintf(stderr, "usage: see header\n"); return 2; }
  bool random = !strcmp(argv[1], "random");
  uint32_t tohost = 0;
  uint64_t limit = 200000;
  Iss iss(RAM);
  if (random) {
    rng.seed(strtoul(argv[2], 0, 0));
    limit = strtoull(argv[3], 0, 0);
    generate(iss.mem);
  } else {
    std::ifstream f(argv[2], std::ios::binary);
    std::vector<char> b((std::istreambuf_iterator<char>(f)), {});
    if (b.empty() || b.size() > RAM) { printf("bad image %s\n", argv[2]); return 2; }
    memcpy(iss.mem.data(), b.data(), b.size());
    tohost = strtoul(argv[3], 0, 16);
  }
  std::vector<uint8_t> mem = iss.mem;       // the DUT has its own copy
  auto rd = [&](uint32_t a) { uint32_t v = 0; if (iss.in_ram(a)) memcpy(&v, &mem[a - Iss::BASE], 4); return v; };

  auto *d = new Vrv32_core;
  uint64_t cycles = 0, retired = 0, traps = 0, irqs = 0, stores = 0;
  uint32_t fetch = 0; int wait = -1; bool irq_t = false, irq_e = false;
  int slow = random ? rnd(3) : 0;           // 0: 1-cycle bus, else random wait states
  d->clk = 0; d->rst_n = 0; d->irq_timer = 0; d->irq_ext = 0; d->dmem_ack = 0;
  for (int i = 0; i < 4; i++) { d->clk ^= 1; d->eval(); }
  d->rst_n = 1; d->clk = 0; d->eval();

  struct { bool on, w; uint32_t a, d, s; } held = {false, false, 0, 0, 0};
  const char *fail = nullptr; int status = -1;
  while (!fail && status < 0 && retired < limit && cycles < limit * 60) {
    // clock is low: drive inputs, let combinational logic settle
    if (random && !irq_t && !rnd(150)) irq_t = true;
    if (random && !irq_e && !rnd(300)) irq_e = true;
    d->irq_timer = irq_t; d->irq_ext = irq_e;
    d->dmem_ack = 0; d->eval();
    if (d->dmem_req) {
      if (wait < 0) wait = slow ? rnd(5) : (d->dmem_we ? 0 : 1);
      if (wait == 0) {
        d->dmem_ack = 1; d->dmem_err = !iss.in_ram(d->dmem_addr); d->dmem_rdata = rd(d->dmem_addr);
      } else d->dmem_rdata = rng();         // garbage until ack
    }
    d->eval();
    fetch = d->imem_addr;
    bool ack = d->dmem_req && d->dmem_ack;
    bool wr = ack && d->dmem_we && !d->dmem_err;
    if (held.on && (!d->dmem_req || d->dmem_addr != held.a || d->dmem_wdata != held.d ||
                    d->dmem_wstrb != held.s || d->dmem_we != held.w)) fail = "bus request changed before ack";
    held = {d->dmem_req && !ack, (bool)d->dmem_we, d->dmem_addr, d->dmem_wdata, d->dmem_wstrb};
    uint32_t wa = d->dmem_addr, wd = d->dmem_wdata, ws = d->dmem_wstrb;

    if (d->rvfi_valid && !fail) {
      if (d->rvfi_intr) {
        bool ext = irq_e;
        if (!(iss.mstatus & 8) || !(irq_e || irq_t)) fail = "interrupt taken while masked";
        iss.interrupt(ext ? 11 : 7);
        if (!fail && d->rvfi_pc != iss.mepc) fail = "interrupt pc";
        (ext ? irq_e : irq_t) = false; irqs++;
      } else {
        Commit c = iss.step(d->rvfi_rd_wdata);
        if (getenv("TRACE")) printf("T %08x %08x x%d=%08x%s\n", c.pc, c.instr, c.rd, c.wdata, c.trap ? " trap" : "");
        retired++; traps += c.trap; stores += c.store;
        if (c.pc != d->rvfi_pc) fail = "pc";
        else if (c.instr != d->rvfi_instr) fail = "instruction";
        else if (c.trap != (bool)d->rvfi_trap) fail = "trap";
        else if (c.rd != d->rvfi_rd) fail = "rd";
        else if (c.wdata != d->rvfi_rd_wdata) fail = "rd value";
        else if (c.store != wr) fail = "store enable";
        else if (wr) {
          uint32_t mask = 0; for (int k = 0; k < 4; k++) if (ws >> k & 1) mask |= 0xffu << 8 * k;
          if (wa != c.saddr || ws != c.sstrb || (wd & mask) != (c.sdata & mask)) fail = "store data";
          if (tohost && wa == tohost) status = (wd & mask) == 1 ? 0 : (int)(wd >> 1);
        }
        if (fail)
          printf("MISMATCH %s after %llu instructions\n  dut pc=%08x instr=%08x rd=x%d data=%08x trap=%d\n"
                 "  iss pc=%08x instr=%08x rd=x%d data=%08x trap=%d\n", fail, (unsigned long long)retired,
                 d->rvfi_pc, d->rvfi_instr, d->rvfi_rd, d->rvfi_rd_wdata, d->rvfi_trap,
                 c.pc, c.instr, c.rd, c.wdata, c.trap);
      }
    } else if (wr) fail = "store without retirement";

    d->clk = 1; d->eval();
    if (ack) wait = -1; else if (wait > 0) wait--;
    if (wr) for (int k = 0; k < 4; k++) if (ws >> k & 1) mem[wa - Iss::BASE + k] = wd >> 8 * k;
    d->imem_rdata = rd(fetch & ~3u);
    d->eval();
    d->clk = 0; d->eval();
    cycles++;
  }
  if (!fail && mem != iss.mem) fail = "final memory image";
  if (!fail && random && retired < limit) fail = "timeout";
  if (!fail && !random && status != 0) fail = status < 0 ? "no tohost write" : "test reported failure";
  printf("%s %s %s instr=%llu cycles=%llu cpi=%.2f traps=%llu irqs=%llu stores=%llu%s%s\n", fail ? "FAIL" : "PASS",
         argv[1], argv[2], (unsigned long long)retired, (unsigned long long)cycles, retired ? (double)cycles / retired : 0,
         (unsigned long long)traps, (unsigned long long)irqs, (unsigned long long)stores, fail ? " reason=" : "", fail ? fail : "");
#if VM_COVERAGE
  if (const char *f = getenv("COV_FILE")) VerilatedCov::write(f);
#endif
  delete d;
  return fail ? 1 : 0;
}
