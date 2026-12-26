#!/usr/bin/env python3
"""Small Liberty reader. Extracts pin directions, logic functions and flop/latch
groups, and can emit functional Verilog models for gate-level simulation."""
import json, re, sys

TOK = re.compile(r'"(?:[^"\\]|\\.)*"|[A-Za-z0-9_.+\-\[\]*/!&|^\']+|[{}():;,]')


def parse(text):
    text = re.sub(r'/\*.*?\*/', ' ', text, flags=re.S).replace('\\\n', ' ')
    toks = TOK.findall(text)
    pos = 0

    def group():
        nonlocal pos
        attrs, subs = {}, []
        while toks[pos] != '}':
            name = toks[pos]; pos += 1
            if toks[pos] == ':':
                pos += 1; val = []
                while toks[pos] != ';': val.append(toks[pos]); pos += 1
                pos += 1
                attrs[name] = ' '.join(val).strip('"')
            elif toks[pos] == '(':
                pos += 1; args = []
                while toks[pos] != ')':
                    if toks[pos] != ',': args.append(toks[pos].strip('"'))
                    pos += 1
                pos += 1
                if toks[pos] == '{':
                    pos += 1
                    a, s = group(); pos += 1
                    subs.append((name, args, a, s))
                elif toks[pos] == ';': pos += 1
            else: pos += 1
        return attrs, subs

    while toks[pos] != '{': pos += 1
    pos += 1
    return group()


def load(path):
    cells = {}
    for kind, args, attrs, subs in parse(open(path).read())[1]:
        if kind != 'cell': continue
        c = {'area': float(attrs.get('area', 0)), 'in': [], 'out': {}, 'ff': None, 'latch': None,
             'icg': 'clock_gating_integrated_cell' in attrs}
        for k, a, at, _ in subs:
            if k == 'pin':
                if at.get('direction') == 'input': c['in'].append(a[0])
                elif at.get('direction') == 'output': c['out'][a[0]] = at.get('function', '')
            elif k in ('ff', 'latch'): c[k] = {'q': a[0], 'qn': a[1] if len(a) > 1 else None, **at}
        cells[args[0]] = c
    return cells


def verilog_models(cells, used):
    out = ['// Generated from the Liberty functions by dft/liberty.py: zero-delay functional models.']
    for n in sorted(used):
        c = cells[n]
        ports = c['in'] + list(c['out'])
        out.append(f"module {n} ({', '.join(['input ' + p for p in c['in']] + ['output ' + p for p in c['out']])});")
        if c['icg']:
            out += ['  reg en;', '  always_latch if (!CLK) en <= GATE | SCE;' if 'SCE' in ports else
                    '  always_latch if (!CLK) en <= GATE;', '  assign GCLK = CLK & en;']
        elif c['ff']:
            f = c['ff']; q = f['q']
            out.append(f'  reg {q};')
            if f.get('qn'): out.append(f"  wire {f['qn']} = ~{q};")
            sens, body = 'posedge CLK', ''
            for key, v in (('clear', "1'b0"), ('preset', "1'b1")):
                if key in f:
                    pin = re.search(r'\w+', f[key]).group(0)
                    sens += f' or negedge {pin}'; body += f'if (!{pin}) {q} <= {v}; else '
            out.append(f"  always_ff @({sens}) {body}{q} <= {f['next_state']};")
            out += [f'  assign {p} = {fn};' for p, fn in c['out'].items()]
        else:
            out += [f"  assign {p} = {fn if fn not in ('0', '1') else chr(49) + chr(39) + 'b' + fn};" for p, fn in c['out'].items()]
        out.append('endmodule')
    return '\n'.join(out) + '\n'


if __name__ == '__main__':          # liberty.py <lib> <netlist.json> <models.v>
    cells = load(sys.argv[1])
    mod = json.load(open(sys.argv[2]))['modules']['soc_core']
    open(sys.argv[3], 'w').write(verilog_models(cells, {c['type'] for c in mod['cells'].values()}))
