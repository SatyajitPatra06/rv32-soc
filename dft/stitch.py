#!/usr/bin/env python3
"""Connect the scan flops of a mapped netlist into scan chains.

  stitch.py <in.json> <out.json> <chains>

Each chain contains flops of one clock domain only (free-running clk or the
gated core clock), so no lock-up latches are needed between domains."""
import json, sys
from collections import defaultdict

src, dst, want = sys.argv[1], sys.argv[2], int(sys.argv[3])
design = json.load(open(src))
m = design['modules']['soc_core']
domains = defaultdict(list)
for name, c in m['cells'].items():
    if '__sdf' in c['type']:
        domains[c['connections']['CLK'][0]].append(name)
total = sum(map(len, domains.values()))
nxt = 1 + max(b for c in m['cells'].values() for p in c['connections'].values() for b in p if isinstance(b, int))
nxt = max(nxt, 1 + max(b for p in m['ports'].values() for b in p['bits'] if isinstance(b, int)))

chains = []
doms = sorted(domains.items(), key=lambda kv: len(kv[1]))
left = want
for i, (clk, flops) in enumerate(doms):
    n = left if i == len(doms) - 1 else max(1, round(want * len(flops) / total))
    left -= n
    flops.sort()
    size = -(-len(flops) // n)
    chains += [flops[k:k + size] for k in range(0, len(flops), size)]

scan_en = nxt; nxt += 1
scan_in = list(range(nxt, nxt + len(chains))); nxt += len(chains)
scan_out = []
for si, chain in zip(scan_in, chains):
    prev = si
    for name in chain:
        con = m['cells'][name]['connections']
        con['SCE'], con['SCD'] = [scan_en], [prev]
        prev = con['Q'][0]
    scan_out.append(prev)
for name, d, bits in (('scan_en', 'input', [scan_en]), ('scan_in', 'input', scan_in), ('scan_out', 'output', scan_out)):
    m['ports'][name] = {'direction': d, 'bits': bits}
    m['netnames'][name] = {'hide_name': 0, 'bits': bits, 'attributes': {}}
# the placeholder tie cells on SCD/SCE now drive nothing: drop them
used = {b for c in m['cells'].values() for p, bits in c['connections'].items()
        if c['port_directions'][p] == 'input' for b in bits}
used |= {b for p in m['ports'].values() if p['direction'] == 'output' for b in p['bits']}
dead = [n for n, c in m['cells'].items() if '__conb' in c['type'] and not any(
    b in used for p in c['connections'].values() for b in p)]
for n in dead: del m['cells'][n]
json.dump(design, open(dst, 'w'))
json.dump(chains, open(dst.replace('.json', '.chains.json'), 'w'))
print(f"{total} scan flops in {len(chains)} chains, lengths {[len(c) for c in chains]}")
