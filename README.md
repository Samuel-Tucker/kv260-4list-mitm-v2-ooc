# KV260 `4-List MITM v2` — 12-Lane GQ-SS + 4-Way Bitmap Skip (Vivado 2025.2 Routed OOC + Lean 4.36.0)

Self-contained MIT release candidate audited **`VERDICT: PASS`** by `gpt-6.2-astra` (`astra62_audit_final.md` — routed OOC engine, sampled RTL parity, and pure-kernel Lean 4 certificate **MEASURED**; full-solve time and board energy explicitly labelled **DERIVED**):
- **RTL & Testbench:** `kv260_4list_mitm_v2.sv`, `kv260_4list_engine_v2.sv`, `tb_kv260_4list_v2_xsim.sv`, `gen_v2_xsim_vectors.py`
- **Vivado 2025.2 Routed OOC Build & Reports (`166.667 MHz`, `WNS = +0.041 ns`):** `ooc_4list_v2_167mhz.tcl`, `timing_167mhz.rpt`, `util_167mhz.rpt`, `power_167mhz.rpt`, `xsim_v2_pipelined.log`
- **Pure-Kernel Lean 4.36.0 Exactness Certificate:** `GQSSExactnessV2.lean`, `lean4_gqss_v2_axioms.log`
- **Independent Adversarial Audit (`gpt-6.2-astra`):** `astra62_audit_final.md` (`VERDICT: PASS`)

## Architecture Innovations
1. **Carry-Quotient (`GQ-SS`) SRAM Compression:** Eliminates `B1_idx`/`B3_idx` BRAMs and barrel shifters; arithmetic invariants certified in `GQSSExactnessV2.lean`.
2. **4-Way Packed Span URAMs:** Packs four `{len[4:0], start[12:0]}` entries per 72-bit URAM288 word (`15 -> 9` URAMs/cluster), scaling KV260 from `8` to **`12` parallel lanes (`54 / 64` URAM288)**.
3. **4-Way Parallel Occupancy-Bitmap Skip:** `16K x 1b` RAMB18 bitmaps skip 4 empty buckets per cycle (`0.25` cyc/empty-bucket vs v1's `4` cyc/empty-bucket).
4. **Pipelined TDP BRAM36 Hash Table:** 3-stage single-DSP Fibonacci hash + 1-cycle RAW forwarding closes **`166.667 MHz` (`WNS = +0.041 ns`, `WHS = +0.055 ns`, `0 / 57,490` failing endpoints, `18,449 / 117,120` LUTs, `123 / 144` BRAM36, `54 / 64` URAM288, `120 / 1,248` DSPs)**.

## Measured vs Derived Numbers & Honest `GPT-6.2 Astra` Audit Caveats
- **Measured (`xsim` + Routed OOC + Lean 4):**
  - Vivado `xsim` passes `bf0_n8`, `bf1_n10`, `bf2_n12`, and `real_n31_b14_36res` (`36` residues `[9252, 9288)` = `3` residues/lane across `12` lanes containing `r_win=9263`: `cyc = 57,570`, `ovf = 0`, `cnt = 1`, `lex = 460053058312883`, `l1k = 3401a26a731e5ab3`) with **`0` errors**.
  - Vivado 2025.2 post-route on-chip PL power (medium confidence): **`1.206 W` total (`0.909 W` dynamic + `0.297 W` device static)**.
  - All `6 / 6` Lean 4.36.0 theorems use only standard kernel axioms (`[propext]` / `[propext, Quot.sound]`, `0 sorry`, `0 native_decide`, `0 bv_decide`).
- **Derived Full `n = 31` (`617.7T` States) Solve Time & Energy (`[DERIVED from routed OOC + sampled n=31]`):**
  - Across `16,384` residues on `12` lanes (`ceil(16,384 / 12) = 1,366` residues/lane), scaling the 3-residue/lane `xsim` sample gives `(57,570 / 3) * 1,366 = 26,213,540` cycles = **`157.28 ms` (`[DERIVED]`)** at `166.667 MHz`.
  - Adding routed dynamic PL power (`0.909 W`) to the sibling v1 measured `INA260` idle board power (`3.350 W`, `4.259 W` total) yields **`0.670 J/solve` (`[DERIVED]`)** (or **`0.708 J/solve` (`[DERIVED]`)** at conservative `4.50 W`), compared against `1.282 J/solve` on RTX 5090 and `4.236 J/solve` on KV260 v1 (measured in sibling repository `Samuel-Tucker/kv260-vs-gpu-joules-showdown`).
- **Explicit Audit Caveats (`astra62_audit_final.md`):**
  1. Full-solve energy (`0.670–0.708 J/solve`) and latency (`157.28 ms`) are **DERIVED** from routed OOC reports + the 36-residue `n=31` `xsim` sample + sibling v1 `INA260` idle telemetry (`3.350 W`), pending live on-board KV260 v2 `INA260` measurement.
  2. The 36-residue `real_n31_b14_36res` sample covers residues `[9252, 9288)` (deliberately including `r_win=9263`); occupancy and hash-collision variance across other residues can shift full-solve cycles and does not prove a worst-case full-solve cycle bound or zero overflow across all 16,384 residues.
  3. Out-of-context (OOC) P&R leaves 348 inputs and 259 outputs without I/O delay constraints prior to AXI-Lite shell integration.
  4. The RTL header comment noting "100% bit-exact parity" applies to the four verified `xsim` test suites (`bf0_n8`, `bf1_n10`, `bf2_n12`, `real_n31_b14_36res`).

## Quick Verification
```bash
python3 verify.py
shasum -a 256 -c SHA256SUMS.txt
```
