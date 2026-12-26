#!/usr/bin/env python3
"""Flatten a scan netlist into the simple text form read by atpg.cpp.

Full-scan view with test_mode = 1, scan_en = 0 and reset inactive: every flop
output is a controllable input and every flop D pin is an observable output."""
import json, re, sys
sys.path.insert(0, 'dft')
from liberty import load

lib, src, dst = sys.argv[1:4]
cells = load(lib)
m = json.load(open(src))['modules']['soc_core']
nets, const = {}, {'0': 0, '1': 1, 'x': 0}
def nid(b):
    if isinstance(b, str): return const[b]
    return nets.setdefault(b, len(nets) + 2)          # 0 and 1 are the constants

def rpn(expr, pins):
    """Liberty function -> postfix; operands are pin indices."""
    toks = re.findall(r"\w+|[()!&|^']", expr); out, ops = [], []
    prec = {'!': 3, '&': 2, '^': 2, '|': 1}
    for t in toks:
        if t == '(': ops.append(t)
        elif t == ')':
            while ops[-1] != '(': out.append(ops.pop())
            ops.pop()
        elif t in prec:
            while ops and ops[-1] != '(' and prec[ops[-1]] >= prec[t] and t != '!': out.append(ops.pop())
            ops.append(t)
        elif t in '01' and t not in pins: out.append('T' if t == '1' else 'F')
        else: out.append(str(pins.index(t)))
    while ops: out.append(ops.pop())
    return out

fixed = {}
for p, v in (('test_mode', 1), ('scan_en', 0), ('arst_n', 1)): fixed[m['ports'][p]['bits'][0]] = v
pi, po, gates = [], [], []
skip = {'clk', 'arst_n', 'test_mode', 'scan_en', 'scan_in', 'scan_out'}
for n, p in m['ports'].items():
    if n in skip: continue
    for i, b in enumerate(p['bits']):
        (pi if p['direction'] == 'input' else po).append((nid(b), f'{n}[{i}]'))
for n, c in m['cells'].items():
    t = cells[c['type']]; con = c['connections']
    if t['icg']: continue
    if t['ff']:
        pi.append((nid(con['Q'][0]), 'Q:' + n)); po.append((nid(con['D'][0]), 'D:' + n)); continue
    ins = [p for p in t['in']]
    for o, fn in t['out'].items():
        if o in con and con[o]: gates.append((nid(con[o][0]), [nid(con[p][0]) for p in ins], rpn(fn, ins), f'{n}/{o}'))
with open(dst, 'w') as f:
    f.write(f'{len(nets) + 2} {len(pi)} {len(po)} {len(gates)} {len(fixed)}\n')
    for b, v in fixed.items(): f.write(f'{nid(b)} {v}\n')
    for n, s in pi + po: f.write(f'{n} {s.replace(" ", "_")}\n')
    for o, i, r, s in gates: f.write(f'{o} {len(i)} {" ".join(map(str, i))} {len(r)} {" ".join(r)}\n')
print(f'{len(gates)} gates, {len(pi)} controllable and {len(po)} observable points')
