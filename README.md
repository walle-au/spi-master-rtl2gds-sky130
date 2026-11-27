# SPI Master: RTL → GDSII on SKY130 (open-source flow)

A self-learning project: I took the SPI master I wrote for an FPGA SoC lab (PicoRV32 on a Nexys4 DDR, course EL3313 at TEC, Costa Rica) and ran it through a complete open-source ASIC physical-design flow. The goal was to understand every stage (synthesis, floorplan, PDN, placement, CTS, routing, extraction, STA, DRC/LVS) by running it myself and reading the real reports.

- **Tools:** [LibreLane](https://github.com/librelane/librelane) 3.0.17 (Yosys, OpenROAD, Magic, KLayout, Netgen) in Docker
- **PDK:** SkyWater SKY130, standard-cell library `sky130_fd_sc_hd`
- **Design:** `src/spi_master.sv`, an SPI mode-0 master with an 8-bit shift register and a programmable SCLK divider (unchanged from the FPGA lab)
- **Target:** 50 MHz (20 ns), the same clock it ran at on the FPGA

![Final layout](images/layout_baseline.png)

## Results (baseline, 50 MHz)

| Metric | Value |
|---|---|
| Cells after synthesis | 164 (33 flip-flops `dfxtp_2`), 1 890 µm² (flip-flops are 37 % of the area) |
| Cells after P&R | 293 standard cells: +53 timing/fanout buffers, +8 clock-tree buffers, +67 well taps |
| Total instances (incl. 464 decap, 141 fill) | 898 |
| Die / core | 79.8 × 90.5 µm / 68.5 × 68.0 µm (4 661 µm²) |
| Utilization | 40 % target → 57 % final |
| Worst setup slack (ss, 100 °C, 1.60 V) | **+10.18 ns** (tt: +13.0 ns) |
| Worst hold slack (ff, −40 °C, 1.95 V) | **+0.115 ns** |
| Clock tree | 1 root + 4 leaf `clkbuf_16` (9/8/8/8 flops per leaf) + 3 dummy loads |
| Total power (tt) | 0.16 mW (46 % clock network) |
| Wirelength | 4 415 µm |
| IR drop (worst) | 0.17 mV |
| DRC (Magic + KLayout) / LVS / antenna | **0 / clean / 0** |
| Max-slew violations (ss corners) | **33** → fixed below |

### Critical setup path (ss corner)

```
clk_div_i[0] (input delay 4 ns, 20 % of the period from the generic SDC)
  → input buffer → or2 → and4 → o2111a        (tick_q + 1 == clk_div_i comparator)
  → a31oi → fanout33 (weak buffer, fanout 10, 1.14 ns, slew 0.73 ns)
  → nor2 → a31o → hold51 (delay cell, 1.17 ns) → flip-flop D
arrival 9.87 ns, required 20.05 ns → slack +10.18 ns
```

- The path starts at an **input port** because the generic SDC assumes inputs arrive 4 ns late.
- A **hold-fix delay cell** sits on the setup-critical path: the same flip-flop also has a short path that violated hold in the fast corner, and the resizer fixed it by adding delay right before the D pin. Setup had 10 ns of margin, so the extra delay was harmless.
- Every cell is roughly **2× slower** in the ss corner than in tt (for example `fanout33`: 0.62 ns → 1.14 ns). That is why setup is signed off in the slow corner and hold in the fast one.

Full reports are in [`results/baseline/`](results/baseline/).

## Fixing the 33 max-slew violations

**Diagnosis.** The 33 violating pins were really **three control nets with fanout 10**, each driven by a weak buffer. One of them is the select line of the eight `mux2` cells for the shift register (load vs. shift). The violations appeared only in the ss corners. The default `MAX_FANOUT_CONSTRAINT` is 10, so a net with exactly 10 loads was not flagged. Also, the resizer ran only after global placement, on estimated wires.

**Fix.** I set `MAX_FANOUT_CONSTRAINT: 6` ([`configs/config_fanout6.json`](configs/config_fanout6.json)).

| Metric | Baseline | Fanout ≤ 6 |
|---|---|---|
| Max-slew violations | 33 | **0** |
| Setup WS (ss) | +10.18 ns | +9.67 ns |
| Hold WS | +0.115 ns | +0.116 ns |
| Power (tt) | 0.162 mW | **0.216 mW (+33 %)** |
| Clock-network power | 74 µW | **126 µW (+69 %)** |
| Leaf clock buffers | 4 | 8 |
| Wirelength | 4 415 µm | 5 287 µm |
| Utilization | 57 % | 64 % |

**The fix worked, but it was not free.** The fanout limit also applied to clock-tree synthesis, which doubled the number of leaf clock buffers. Since the clock network toggles every cycle, power rose 33 %. A more targeted option would be post-global-route repair (`RUN_POST_GRT_DESIGN_REPAIR`), which only touches data nets. I have not tried it yet.

## Experiments: breaking it on purpose

Script: [`scripts/sweep.sh`](scripts/sweep.sh) (uses `--run-tag` and `-c KEY=VALUE` overrides). Summary: [`results/sweeps/summary_table.txt`](results/sweeps/summary_table.txt).

### Clock-period sweep (slow corner)

| Period | Setup WS | TNS | Failing endpoints | Utilization |
|---|---|---|---|---|
| 10 ns | +2.13 | 0 | 0 | 57 % |
| 7 ns | +0.15 | 0 | 0 | 57 % |
| 5 ns | −0.45 | −8.8 | 30 / 33 | 62 % |
| 4 ns | −1.25 | −37.7 | 33 | 65 % |
| 3 ns | −2.28 | −71.0 | 33 | 66 % |

- **The design closes at 7 ns (~143 MHz) and saturates at about 5.25 ns.** A tighter clock makes the tool optimize harder (gate upsizing to `_4` cells, rebuffering, gate cloning), so the estimate "period − slack" improves as you push. Past ~5.25 ns it stops improving.
- At that point the critical path is **register-to-register through the 8-bit `tick_q + 1` incrementer** and its compare. Going faster would need an RTL change, for example a down-counter that compares against zero, or registering `tick_done` one cycle earlier.

### Core-utilization sweep

| Target | Outcome |
|---|---|
| 60 % | Completed, but final utilization 86 %, wirelength +46 % (routing detours) and 76 slew violations |
| 75 % | **Failed**: `[DPL-0036] Detailed placement failed`. Buffers added by the resizer could not be legalized |
| 90 % | **Failed**: `[GPL-0301] Utilization 119 % exceeds 100 %`. Cells plus taps did not fit in the core |

A low starting utilization is not wasted area: it is room for buffering, CTS and routing.

## OpenROAD GUI

| Layers and PDN | Flip-flops only | Timing report |
|---|---|---|
| ![](images/openroad_gui_layers.png) | ![](images/openroad_gui_flipflops.png) | ![](images/openroad_gui_timing.png) |

## How to reproduce

```bash
docker pull ghcr.io/librelane/librelane:3.0.17
docker run --rm -it -v librelane-pdk:/pdk -v "$PWD":/design -w /design \
  ghcr.io/librelane/librelane:3.0.17 librelane --pdk-root /pdk config.json
# the first run downloads the SKY130 PDK; the flow takes about 1.5 min
```

Results go to `runs/<RUN>/` (not committed, about 70 MB per run). Useful files there:

- `final/metrics.json`
- `*-openroad-stapostpnr/<corner>/max.rpt` and `min.rpt`
- `final/gds/spi_master.gds`

## AI usage

I used an AI assistant (Claude, by Anthropic) as a tutor during this project. It explained each flow stage, suggested Unix commands to inspect the reports, helped diagnose the slew violations and drafted the sweep scripts and this README. I ran the flow, inspected the layout in the GUI, chose the fixes and checked the results myself. The RTL is my original lab design; its FSM structure was reviewed with AI assistance during the lab, as noted in the file header.

## Limitations

- I used the generic fallback SDC (input/output delay = 20 % of the period), not constraints derived from a real integration context.
- This is an isolated block, not a full chip with pads.
- Not taped out. This is a learning exercise.
