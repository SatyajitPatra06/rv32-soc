// Stuck-at fault simulator and test generator for a full-scan netlist.
//
//   1. random patterns, 64 at a time, with event-driven fault simulation and
//      fault dropping
//   2. for every fault that survives, a SAT miter (good copy versus faulty
//      copy) is solved with z3: a model is a test pattern, UNSAT proves that
//      no pattern can ever detect the fault (redundant logic)
//
// usage: atpg <netlist.txt> <patterns.out> [random-words] [threads]
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <iostream>
#include <mutex>
#include <queue>
#include <random>
#include <string>
#include <thread>
#include <vector>
using namespace std;
typedef uint64_t W;

struct Gate { int out; vector<int> in; vector<string> rpn; W tt = 0; int level = 0; };
struct Fault { int gate, pin; bool sa; int state = 0; };   // pin -1 = output (or a bare net: gate < 0)
enum { UNDET = 0, DET = 1, REDUNDANT = 2, ABORT = 3 };

static int nNets;
static vector<Gate> g;
static vector<int> PI, PO, driver;
static vector<vector<int>> fan;                             // net -> gates
static vector<int> fixedVal;                                // -1 = free
static vector<char> isPO;

static W evalTT(W tt, const W *v, int n) {
  // Shannon expansion on the truth table, 64 patterns in parallel
  if (n == 0) return tt & 1 ? ~0ull : 0;
  int half = 1 << (n - 1);
  W lo = tt & (half >= 64 ? ~0ull : (1ull << half) - 1), hi = tt >> half;
  W s = v[n - 1];
  if (lo == hi) return evalTT(lo, v, n - 1);
  return (evalTT(hi, v, n - 1) & s) | (evalTT(lo, v, n - 1) & ~s);
}
static W evalGate(const Gate &x, const W *val, int fpin = -2, W fv = 0) {
  W v[8];
  for (size_t i = 0; i < x.in.size(); i++) v[i] = (int)i == fpin ? fv : val[x.in[i]];
  return evalTT(x.tt, v, (int)x.in.size());
}

struct Sim {                                                // one per thread
  vector<W> good, bad; vector<int> touched; vector<char> dirty, queued;
  priority_queue<pair<int, int>, vector<pair<int, int>>, greater<>> q;
  Sim() : good(nNets), bad(nNets), dirty(nNets), queued(g.size()) {}
  void setGood() { good[0] = 0; good[1] = ~0ull; for (int n = 0; n < nNets; n++) if (fixedVal[n] >= 0) good[n] = fixedVal[n] ? ~0ull : 0;
                   for (auto &x : g) good[x.out] = evalGate(x, good.data()); bad = good; }
  void change(int n, W v) {
    if (bad[n] == v) return;
    bad[n] = v; if (!dirty[n]) { dirty[n] = 1; touched.push_back(n); }
    for (int k : fan[n]) if (!queued[k]) { queued[k] = 1; q.push({g[k].level, k}); }
  }
  W run(const Fault &f) {                                   // returns the detecting patterns
    W sv = f.sa ? ~0ull : 0; int fg = f.gate, fnet = -1;
    if (f.pin >= 0) change(g[fg].out, evalGate(g[fg], good.data(), f.pin, sv));
    else { fnet = f.gate >= 0 ? g[f.gate].out : -f.gate - 1; change(fnet, sv); }
    while (!q.empty()) {
      int k = q.top().second; q.pop(); queued[k] = 0;
      if (g[k].out == fnet) continue;
      change(g[k].out, k == fg && f.pin >= 0 ? evalGate(g[k], bad.data(), f.pin, sv) : evalGate(g[k], bad.data()));
    }
    W det = 0;
    for (int n : touched) { if (isPO[n]) det |= good[n] ^ bad[n]; bad[n] = good[n]; dirty[n] = 0; }
    touched.clear();
    return det;
  }
};

// Returns 1 with a pattern, 0 if proved untestable, -1 on timeout.
static int solve(const Fault &f, vector<char> &pat, int id) {
  int fnet = f.pin >= 0 ? g[f.gate].out : f.gate >= 0 ? g[f.gate].out : -f.gate - 1;
  vector<char> cone(nNets), need(nNets); vector<int> st{fnet}; cone[fnet] = 1;
  while (!st.empty()) { int n = st.back(); st.pop_back(); for (int k : fan[n]) if (!cone[g[k].out]) { cone[g[k].out] = 1; st.push_back(g[k].out); } }
  vector<int> obs; for (int n : PO) if (cone[n]) obs.push_back(n);
  sort(obs.begin(), obs.end()); obs.erase(unique(obs.begin(), obs.end()), obs.end());
  if (obs.empty()) return 0;
  st = obs; for (int n : obs) need[n] = 1;
  if (!need[fnet]) { need[fnet] = 1; st.push_back(fnet); }
  while (!st.empty()) { int n = st.back(); st.pop_back(); if (driver[n] < 0) continue; for (int i : g[driver[n]].in) if (!need[i]) { need[i] = 1; st.push_back(i); } }
  int nv = nNets; vector<int> bv(nNets);                    // good variable = net+1
  auto G = [](int n) { return n + 1; };
  for (int n = 0; n < nNets; n++) bv[n] = cone[n] && need[n] ? ++nv : G(n);
  string cnf; long nc = 0;
  auto cl = [&](const vector<int> &c) { for (int l : c) { cnf += to_string(l); cnf += ' '; } cnf += "0\n"; nc++; };
  auto enc = [&](const Gate &x, function<int(int)> in, int out, int fpin) {
    int n = (int)x.in.size();
    for (int r = 0; r < 1 << n; r++) {
      if (fpin >= 0 && (r >> fpin & 1) != f.sa) continue;
      vector<int> c; for (int i = 0; i < n; i++) if (i != fpin) c.push_back(r >> i & 1 ? -in(x.in[i]) : in(x.in[i]));
      c.push_back(x.tt >> r & 1 ? out : -out); cl(c);
    }
  };
  cl({-G(0)}); cl({G(1)});
  for (int n = 0; n < nNets; n++) if (need[n] && fixedVal[n] >= 0) cl({fixedVal[n] ? G(n) : -G(n)});
  for (size_t k = 0; k < g.size(); k++) {
    if (!need[g[k].out]) continue;
    enc(g[k], G, G(g[k].out), -1);
    if (cone[g[k].out] && g[k].out != fnet) enc(g[k], [&](int n) { return bv[n]; }, bv[g[k].out], -1);
  }
  if (f.pin >= 0) enc(g[f.gate], G, bv[fnet], f.pin); else cl({f.sa ? bv[fnet] : -bv[fnet]});
  vector<int> any;
  for (int n : obs) { int d = ++nv; any.push_back(d); cl({-d, G(n), bv[n]}); cl({-d, -G(n), -bv[n]}); }
  cl(any);
  string fn = "build/dft/f" + to_string(id) + ".cnf";
  { ofstream o(fn); o << "p cnf " << nv << " " << nc << "\n" << cnf; }
  FILE *p = popen(("z3 -dimacs -T:20 " + fn + " 2>/dev/null").c_str(), "r");
  string s; char buf[65536]; while (size_t n = fread(buf, 1, sizeof buf, p)) s.append(buf, n); pclose(p);
  if (s.find("UNSAT") != string::npos) return 0;
  size_t at = s.find("\nv "); if (at == string::npos) return -1;
  vector<char> m(nv + 1); const char *c = s.c_str() + at;
  while (*c) { if (*c == '-' || isdigit(*c)) { long v = strtol(c, (char **)&c, 10); if (v > 0) m[v] = 1; } else c++; }
  pat.resize(PI.size()); for (size_t i = 0; i < PI.size(); i++) pat[i] = m[G(PI[i])];
  return 1;
}

int main(int argc, char **argv) {
  ifstream f(argv[1]); int npi, npo, ng, nf; f >> nNets >> npi >> npo >> ng >> nf;
  int words = argc > 3 ? atoi(argv[3]) : 256, T = argc > 4 ? atoi(argv[4]) : 8;
  fixedVal.assign(nNets, -1); fixedVal[0] = 0; fixedVal[1] = 1;
  for (int i = 0; i < nf; i++) { int n, v; f >> n >> v; fixedVal[n] = v; }
  string name; PI.resize(npi); PO.resize(npo);
  for (int &n : PI) f >> n >> name;
  for (int &n : PO) f >> n >> name;
  g.resize(ng);
  for (auto &x : g) {
    int k; f >> x.out >> k; x.in.resize(k); for (int &i : x.in) f >> i; f >> k; x.rpn.resize(k); for (auto &s : x.rpn) f >> s;
    for (int r = 0; r < 1 << x.in.size(); r++) {
      vector<int> s;
      for (auto &t : x.rpn) {
        if (t == "!") s.back() ^= 1;
        else if (t == "&" || t == "|" || t == "^") { int b = s.back(); s.pop_back(); int &a = s.back(); a = t == "&" ? a & b : t == "|" ? a | b : a ^ b; }
        else s.push_back(t == "T" ? 1 : t == "F" ? 0 : r >> stoi(t) & 1);
      }
      if (s.at(0)) x.tt |= 1ull << r;
    }
  }
  // topological order
  driver.assign(nNets, -1); for (int i = 0; i < ng; i++) driver[g[i].out] = i;
  vector<int> lvl(nNets, 0); vector<char> done(ng); function<int(int)> lv = [&](int k) { if (done[k]) return g[k].level; done[k] = 1; int m = 0; for (int i : g[k].in) if (driver[i] >= 0) m = max(m, lv(driver[i])); return g[k].level = m + 1; };
  for (int i = 0; i < ng; i++) lv(i);
  stable_sort(g.begin(), g.end(), [](const Gate &a, const Gate &b) { return a.level < b.level; });
  fan.resize(nNets); isPO.assign(nNets, 0); for (int n : PO) isPO[n] = 1;
  for (int i = 0; i < ng; i++) { driver[g[i].out] = i; for (int n : g[i].in) if (fan[n].empty() || fan[n].back() != i) fan[n].push_back(i); }

  vector<Fault> F;                                          // every gate pin, both polarities, uncollapsed
  for (int i = 0; i < ng; i++) for (int p = -1; p < (int)g[i].in.size(); p++) for (int s = 0; s < 2; s++) F.push_back({i, p, (bool)s});
  for (int n : PI) for (int s = 0; s < 2; s++) F.push_back({-n - 1, -1, (bool)s});
  printf("faults: %zu\n", F.size());

  mt19937_64 rng(1); vector<vector<char>> kept; mutex mu;
  auto count = [&](int s) { return count_if(F.begin(), F.end(), [&](const Fault &x) { return x.state == s; }); };
  auto apply = [&](const vector<W> &in, int npat) {          // simulate one word against all live faults
    vector<Sim> sims(T); atomic<size_t> next{0}; vector<W> first(T); vector<thread> th;
    W mask = npat == 64 ? ~0ull : (1ull << npat) - 1;
    for (int t = 0; t < T; t++) th.emplace_back([&, t] {
      for (size_t i = 0; i < PI.size(); i++) sims[t].good[PI[i]] = in[i];
      sims[t].setGood();
      for (size_t a; (a = next.fetch_add(256)) < F.size();) for (size_t i = a; i < min(F.size(), a + 256); i++) if (F[i].state == UNDET) {
        W d = sims[t].run(F[i]) & mask; if (d) { F[i].state = DET; first[t] |= d & -d; } }
    });
    for (auto &x : th) x.join();
    W use = 0; for (W w : first) use |= w;
    for (int b = 0; b < npat; b++) if (use >> b & 1) { vector<char> p(PI.size()); for (size_t i = 0; i < PI.size(); i++) p[i] = in[i] >> b & 1; kept.push_back(p); }
  };
  for (int w = 0; w < words; w++) {
    vector<W> in(PI.size()); for (W &x : in) x = rng();
    for (size_t i = 0; i < PI.size(); i++) if (fixedVal[PI[i]] >= 0) in[i] = fixedVal[PI[i]] ? ~0ull : 0;
    apply(in, 64);
    if ((w & (w + 1)) == 0) { printf("  after %6d random patterns: %.2f%%\n", 64 * (w + 1), 100.0 * count(DET) / F.size()); fflush(stdout); }
  }
  size_t nrand = kept.size(); int calls = 0;
  for (;;) {                                                // SAT in batches, so one pattern can drop many faults
    vector<int> todo; for (size_t i = 0; i < F.size() && (int)todo.size() < 8 * T; i += 1) if (F[i].state == UNDET) todo.push_back((int)i);
    if (todo.empty()) break;
    vector<vector<char>> pats; atomic<size_t> next{0}; vector<thread> th;
    for (int t = 0; t < T; t++) th.emplace_back([&, t] { for (size_t k; (k = next++) < todo.size();) {
      vector<char> p; int r = solve(F[todo[k]], p, t); lock_guard<mutex> l(mu); calls++;
      if (r == 1) pats.push_back(p); else F[todo[k]].state = r == 0 ? REDUNDANT : ABORT; } });
    for (auto &x : th) x.join();
    size_t before = count(UNDET);
    for (size_t a = 0; a < pats.size(); a += 64) {
      int n = (int)min<size_t>(64, pats.size() - a); vector<W> in(PI.size());
      for (int b = 0; b < n; b++) for (size_t i = 0; i < PI.size(); i++) in[i] |= (W)pats[a + b][i] << b;
      apply(in, n);
    }
    if (!pats.empty() && (size_t)count(UNDET) == before) { printf("ERROR: a SAT pattern did not detect its fault\n"); return 1; }
  }
  // Cross-check the UNSAT proofs with the independent simulator.
  { Sim s; for (int w = 0; w < 128; w++) { for (int n : PI) s.good[n] = rng(); s.setGood();
      for (auto &x : F) if (x.state == REDUNDANT && s.run(x)) { printf("ERROR: fault proved untestable but detected\n"); return 1; } } }
  long det = count(DET), red = count(REDUNDANT), ab = count(ABORT);
  printf("random phase kept %zu patterns, SAT added %zu (%d solver calls)\n", nrand, kept.size() - nrand, calls);
  printf("detected %ld, proved untestable %ld, aborted %ld\n", det, red, ab);
  printf("fault coverage %.2f%%   test efficiency %.2f%%\n", 100.0 * det / F.size(), 100.0 * (det + red) / F.size());
  ofstream o(argv[2]); for (auto &p : kept) { for (char c : p) o << (int)c; o << "\n"; }
}
