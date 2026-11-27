#!/usr/bin/env bash
# Imprime una tabla con las métricas de cada run de runs/clk_* y runs/util_*
python3 - << 'PY'
import json, glob, os
print(f"{'run':<12}{'periodo':>8}{'setupWS':>9}{'TNS':>9}{'#vio':>6}{'holdWS':>8}{'slew':>6}{'util%':>7}{'cable':>7}{'DRC':>5}{'Tmin':>7}{'Fmax':>9}")
for d in sorted(glob.glob("runs/clk_*") + glob.glob("runs/util_*")):
    tag = os.path.basename(d)
    f = os.path.join(d, "final", "metrics.json")
    if not os.path.exists(f):
        print(f"{tag:<12}  ** el flujo no terminó, revisá log_{tag}.txt **"); continue
    m = json.load(open(f)); cfg = json.load(open(os.path.join(d, "resolved.json")))
    T = float(cfg["CLOCK_PERIOD"]); ws = m.get("timing__setup__ws", 0)
    tmin = T - ws                       # periodo mínimo estimado
    print(f"{tag:<12}{T:>8.2f}{ws:>9.2f}{m.get('timing__setup__tns',0):>9.2f}"
          f"{m.get('timing__setup_vio__count__corner:max_ss_100C_1v60',0):>6}{m.get('timing__hold__ws',0):>8.3f}"
          f"{m.get('design__max_slew_violation__count__corner:max_ss_100C_1v60',0):>6}"
          f"{100*m.get('design__instance__utilization',0):>7.1f}{m.get('route__wirelength',0):>7}"
          f"{m.get('route__drc_errors',0):>5}{tmin:>7.2f}{1000/tmin:>7.0f}MHz")
PY
