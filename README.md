# KV260 `4-List MITM v2` — Live Silicon Verified (`v2.1-live-ina260`: `0.6144 J` K26 SOM vs `1.2819 J` RTX 5090 = `2.087×`)

> **Update (`v2.1-live-ina260`, 2026-11-29):** The routed OOC engine below has now been wrapped in a full `128-bit MAXIGP2` Zynq UltraScale+ MPSoC AXI4-Lite bitstream (`live_silicon_v2_1/`), closed static timing at **`177.778 MHz` (`WNS = +0.178 ns`, `WHS = +0.010 ns`, `0` DRC errors)**, flashed **LIVE** onto an AMD Kria KV260 at **`166.661 MHz`**, and independently audited **`VERDICT: PASS WITH NOTES`** by `gpt-6.2-astra` (`live_silicon_v2_1/astra62_audit_r3_pass.md`).

## Live Silicon Results (`live_silicon_v2_1/`, ALL `16,384` Residues, `B=14`, `ovf=0`)
- **Preloaded Kernel Energy Headline (`n=31`, `3^31 = 617.7T` states, `key_lex = 460053058312883` EXACT):**
  - **KV260 v2 Live (`12` lanes @ `166.661 MHz`):** `26,013,645` cycles (`156.087 ms` HW, deterministic across 4 runs), K26 SOM `5 V VCC_SOM` module-rail `INA260` (`ina260_u14`, `/sys/class/hwmon/hwmon2/power1_input`) = **`3.5667 W` idle -> `3.9361 W` steady-state mean across `120` live samples** (`3 × 40` samples during 3 consecutive `n=31` solves; peak `3.9600 W`) -> **`0.6144 J/solve`** (`0.6181 J` at peak `3.960 W`).
  - **RTX 5090 Reference (`live_silicon_v2_1/ref_rtx5090_4list_power.json`, NVML GPU device power):** `1.2819 J/solve` CUDA kernel (`4.76 ms` @ `269.31 W`) -> **`2.087×` GPU-to-module energy ratio** on preloaded kernel boundaries (`2.074×` at KV260 peak power).
  - **KV260 v1 Live Reference (`8` lanes @ `142.85 MHz`, same `INA260` rail):** `4.2356 J/solve` HW (`1,174.35 ms` @ `3.607 W`) -> **`6.894×` lower SOM-rail Joules** and **`7.52×` faster**.
- **Full Live Verification Table (`seed=42`, `mod_bits=60`, `B=14`, `16,384` residues, `ovf=0`, `sol_count=1`):**

| Instance | States (`3^n`) | Split | `key_lex` (Exact) | Cycles | HW Time | `INA260` Mean (`n`) | HW Energy (K26 SOM) | Load-Inclusive Est. (`HW+AXI`) |
|---|---:|---|---:|---:|---:|---:|---:|---:|
| `n=28` | `2.29e13` | `7+7+7+7` | `15882269124038` | `5,911,179` | `35.468 ms` | `3.940 W` (`9`) | **`0.1397 J`** | `0.6041 J` |
| `n=29` | `6.86e13` | `7+7+7+8` | `5679667386578` | `9,106,951` | `54.643 ms` | `3.942 W` (`14`) | **`0.2154 J`** | `0.7413 J` |
| `n=30` | `2.06e14` | `7+8+7+8` | `51117006479209` | `12,914,545` | `77.490 ms` | `3.950 W` (`20`) | **`0.3061 J`** | `0.9036 J` |
| **`n=31`** | **`6.18e14`** | **`7+8+8+8`** | **`460053058312883`** | **`26,013,645`** | **`156.087 ms`** | **`3.936 W` (`120`)** | **`0.6144 J`** | **`1.2852 J`** |

- **Additional Live Silicon Checks:** `40/40` live brute-force parity (`32` at `n=8,10 B=4` + `8` at `n=10 mod_bits=60 B=14`, `0` overflows); AXI4-Lite audit rules verified live (`FIX1_DLY=1` in XSim, `FIX2 WR_BUSY_DROPS=4/4` live during `n=30`, `FIX3_MIRROR=0/6` live, `WSTRB=OK`); full-chip fabric = `20,268/117,120` LUTs (`17.31%`), `20,447/234,240` FFs (`8.73%`), `123/144` BRAM tile equivalents (`90 RAMB36E2 + 66 RAMB18E2`), `54/64` URAM288 (`84.38%`), `120/1,248` DSPs (`9.62%`).
- **Explicit Measurement Boundaries (per `astra62_audit_r3_pass.md`):**
  1. **Sensor rail:** KV260 `INA260` (AMD DS986/UG1089) measures the **5 V `VCC_SOM` rail** feeding the K26 SOM (PS ARM + PL FPGA + LPDDR4 + SOM PMIC); it does **not** measure 12 V carrier-board wall input (carrier DC-DC, Ethernet/USB, fan). RTX 5090 NVML measures **GPU PCIe device power** (excluding host CPU/RAM/motherboard/PSU).
  2. **Load-inclusive estimate (`1.2852 J` vs RTX 5090 `1.6735 J` total):** Applies active SOM solve power (`3.9361 W`) to `wall_ms (156.085 ms) + Python /dev/mem AXI load_ms (170.44 ms) = 326.525 ms`. Load power was not separately sampled, and unoptimized Cortex-A53 Python table preparation (`prep_ms = 323.05 ms`, total `649.575 ms`) is excluded; end-to-end host-included energy is not claimed as a win.
  3. **Bitstream Release Assets:** `kv260-4list-mitm-v2.bit.bin` (`b8df54edee4024df6fd610cb4ffaae31df1cc39415d30b144853e14638d7dd1a`) and `kv260-4list-mitm-v2.dtbo` (`cc8372eee22d21f7fbcfe91473f62eb793f5115c3b3bc84453af93f3ec8173e0`) are attached to GitHub Release `v2.1-live-ina260` and match `live_silicon_v2_1/BITSTREAM_SHA256.txt`.

```bash
python3 verify.py
python3 live_silicon_v2_1/verify_live.py
shasum -a 256 -c SHA256SUMS.txt
shasum -a 256 -c live_silicon_v2_1/SHA256SUMS_LIVE_PUBLIC.txt
```

---

## Original `v2.0` Routed OOC + Lean 4 Release Notes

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
