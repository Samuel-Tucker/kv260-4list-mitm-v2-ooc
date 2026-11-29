# Defoe Hybrid Technical Fact Brief — KV260 `4-List MITM v2` (12-Lane GQ-SS + 4-Way Bitmap Skip, Vivado 2025.2 OOC `166.67 MHz`)

- **Package:** `kv260-4list-mitm-v2-ooc` (MIT License)
- **Target Device:** AMD/Xilinx Kria KV260 (`xck26-sfvc784-2LV-c`)
- **Independent Adversarial Audit (`gpt-6.2-astra`):** **`VERDICT: PASS`** (`astra62_audit_final.md`) for the routed OOC engine, sampled RTL parity, and pure-kernel Lean 4 certificate, with full-solve energy explicitly labelled **DERIVED**.

## Measured Receipts (Vivado 2025.2 `xsim` + Routed OOC P&R + Pure-Kernel Lean 4.36.0)
- **Vivado `xsim` RTL Parity (`xsim_v2_pipelined.log`, 0 errors):**
  - `bf0_n8`: `cyc = 132`, `ovf = 0`, `cnt = 1`, `lex = 6168`, `l1k = 800000000001818` (**EXACT**)
  - `bf1_n10`: `cyc = 246`, `ovf = 0`, `cnt = 1`, `lex = 35973`, `l1k = a00000000008c85` (**EXACT**)
  - `bf2_n12`: `cyc = 865`, `ovf = 0`, `cnt = 1`, `lex = 496727`, `l1k = 1200000000079457` (**EXACT**)
  - `real_n31_b14_36res` (unmodified canonical `seed=42, n=31, B=14, split=7+8+8+8`, 36 residues `[9252, 9288)` = 3 full residues/lane across all 12 lanes containing `r_win=9263`): `cyc = 57,570`, `ovf = 0`, `cnt = 1`, `lex = 460053058312883`, `l1k = 3401a26a731e5ab3` (**EXACT**)
- **Real Vivado 2025.2 Routed OOC (`ooc_4list_v2_167mhz.tcl`, `timing_167mhz.rpt`, `util_167mhz.rpt`, `power_167mhz.rpt`):**
  - Clock: **`166.667 MHz`** (`6.000 ns` period, exact Zynq UltraScale+ `PL0` `1000/6 MHz` divider)
  - Setup / Hold / Pulse Width: **`WNS = +0.041 ns`**, **`WHS = +0.055 ns`**, **`WPWS = +2.200 ns`**, **`0 / 57,490` failing endpoints**
  - Utilization: **`18,449 / 117,120` LUTs (`15.75%`)**, **`17,901 / 234,240` FFs (`7.64%`)**, **`123 / 144` Block RAM Tiles (`85.42%`)**, **`54 / 64` URAM288 (`84.38%`)**, **`120 / 1,248` DSPs (`9.62%`)**
  - Vivado Post-Route On-Chip PL Power (Medium Confidence): **`1.206 W` total (`0.909 W` dynamic + `0.297 W` device static)**
- **Pure-Kernel Lean 4.36.0 (`GQSSExactnessV2.lean`, `lean4_gqss_v2_axioms.log`):**
  - `6 / 6` named theorems (`mod_mul_div_eq`, `phase1_carry_quotient`, `phase2_borrow_quotient`, `occupancy_bitmap_exactness`, `quad_partition_complete`, `quad_partition_unique`) compiled clean (`0 sorry`, `0 native_decide`, `0 bv_decide`, standard `[propext]` / `[propext, Quot.sound]` only).

## Derived Full `n = 31` (`617.7T` States) Solve Time & Energy (Explicitly `[DERIVED]`)
- **Residue Schedule:** `16,384` residues distributed across `12` parallel lanes => `ceil(16,384 / 12) = 1,366` residues max per lane.
- **Derived Cycles (`[DERIVED]` from 3-residue/lane `xsim` sample `57,570`):** `(57,570 / 3) * 1,366 = 26,213,540` cycles (**`6.40×` fewer cycles** than KV260 v1's measured `167,757,195`).
- **Derived Solve Time (`[DERIVED]` @ routed `166.667 MHz`):** `26,213,540 / 166.667e6 = 157.28 ms` (`0.1573 s`, **`7.47×` faster** than KV260 v1's measured `1,174.35 ms`).
- **Derived Board Energy (`[DERIVED]`):**
  - Combining sibling `kv260-vs-gpu-joules-showdown` measured INA260 idle (`3.350 W`) + Vivado routed dynamic PL power (`0.909 W`) = **`4.259 W`** => **`0.670 J/solve`** (**`1.91×` less energy than RTX 5090's measured `1.282 J/solve`** and **`6.32×` less than KV260 v1's measured `4.236 J/solve`**).
  - At conservative **`4.50 W`** board active power => **`0.708 J/solve`** (**`1.81×` below RTX 5090's `1.282 J/solve`**).

## Honest Caveats & Boundaries (Audited by `GPT-6.2 Astra`)
1. **No Live KV260 Board Run Yet:** Live `kv260` hardware was reserved by a sibling overnight run (`bincam-10k-v2`), so full-solve time and energy are **`[DERIVED]`** from live `xsim` cycles + routed Vivado OOC timing/power + sibling measured v1 INA260 idle power (`3.350 W`).
2. **Sampled vs Full 16,384-Residue `xsim`:** The `real_n31_b14_36res` `xsim` run simulates 36 residues `[9252, 9288)` (deliberately containing `r_win=9263`). Per-residue occupancy and hash-collision variance across the remaining `16,348` residues can shift the exact full-solve cycle count slightly; full-board INA260 validation is the next step once `kv260` is idle.
3. **OOC I/O Delays:** Out-of-context P&R leaves 348 input and 259 output module pins unconstrained (expected before AXI-Lite shell integration).
4. **Comparison Baselines:** RTX 5090 (`1.282 J/solve`, `269.3 W`) and KV260 v1 (`4.236 J/solve`, `3.607 W`, `3.350 W` idle) are referenced from sibling package `kv260-vs-gpu-joules-showdown` in this repository.
