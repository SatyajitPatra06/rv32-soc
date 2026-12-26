#!/usr/bin/env python3
"""Print the sign-off numbers that matter from a LibreLane run."""
import json, pathlib, sys
run = pathlib.Path(sys.argv[1])
f = run / "final" / "metrics.json"
if not f.exists():
    states = sorted(run.glob("*/state_out.json"))
    if not states: sys.exit("no metrics found")
    f = states[-1]; m = json.load(open(f)).get("metrics", {}); print(f"run incomplete, last step {f.parent.name}")
else: m = json.load(open(f))
KEYS = ["design__instance__count__stdcell", "design__instance__area__stdcell", "design__die__area", "design__instance__utilization",
        "timing__setup__ws", "timing__setup__wns", "timing__setup__tns", "timing__hold__ws", "timing__hold__tns",
        "timing__setup_vio__count", "timing__hold_vio__count", "design__max_slew_violation__count", "design__max_cap_violation__count",
        "clock__skew__worst_setup", "power__total", "route__wirelength", "route__drc_errors", "magic__drc_error__count",
        "klayout__drc_error__count", "design__lvs_error__count", "antenna__violating__nets", "design_powergrid__drop__worst"]
print("| metric | value |\n|---|---|")
for k in KEYS:
    for n in sorted(m):
        if n == k or (n.startswith(k + "__corner:") and k in ("timing__setup__ws", "timing__hold__ws")): print(f"| {n} | {m[n]} |")
