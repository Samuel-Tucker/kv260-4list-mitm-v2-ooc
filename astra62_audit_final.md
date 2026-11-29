### Candidate 1 — `kv260-4list-mitm-v2-ooc`

**VERDICT: PASS** for the routed OOC engine and sampled RTL parity. Full-solve energy is **DERIVED**.

- XSim passed `bf0_n8`, `bf1_n10`, `bf2_n12` and `real_n31_b14_36res` with **0 errors**. The n=31 receipt records `cyc=57570`, `ovf=0`, `cnt=1`, `lex=460053058312883`, `l1k=3401a26a731e5ab3`. The testbench checks both keys exactly but accepts `cnt ≥ 1` for this case. The exact count of one is an observation.
- Routed timing met **6.000 ns** at 166.667 MHz, with WNS **+0.041 ns**, WHS **+0.055 ns** and **0/57,490** failing endpoints for both setup and hold. The design uses **18,449/117,120 LUTs**, **123/144 BRAM36-equivalent tiles**, **54/64 URAMs** and **120/1,248 DSPs**. The OOC report leaves 348 inputs and 259 outputs without I/O delays.
- The projection checks out. `⌈16,384/12⌉ = 1,366` and `(57,570/3) × 1,366 = 26,213,540` cycles, or **157.28 ms**. The sample covers residues `[9252, 9288)`, deliberately including the known winner. Its elapsed time reflects the slowest of 12 lanes over three residues each. Occupancy and hash collisions can change that time elsewhere. The sample establishes neither a full-solve cycle bound nor zero overflow across all residues.
- Vivado reports **0.909 W dynamic**, medium confidence. Adding the supplied v1 idle reading of **3.350 W** gives **4.259 W** and **0.670 J/solve**. At **4.50 W**, the estimate is **0.708 J/solve**. The permitted files contain no live v2 energy receipt or independent receipts for the supplied measured comparisons of **1.282 J/solve** on RTX 5090 and **4.236 J/solve** on KV260 v1.
- All six named Lean results use only `propext` and/or `Quot.sound`. They certify arithmetic, bitmap and partition properties. The RTL comment claiming “100% bit-exact parity” exceeds the demonstrated test coverage.

### Candidate 2 — `exact3-7-16g-ipu1-lean4`

**VERDICT: PASS**

- All 16 Lean gate triples match the JSON in order, including opcode 2’s `(!a) && b` semantics. Independent evaluation of unnegated tap 22 returned **128/128 correct** for Hamming weight exactly three. The circuit uses **6 nonlinear gates and 10 XORs**.
- Both theorem receipts report exactly `[propext]`, matching the corrected header. The IPU 1 log records lock acquisition, the 16-live-gate hit, one direct winner exported and clean completion. It also contains a nonfatal `libnuma` warning.

### Candidate 3 — `lop3-sum9-ists-lean4`

**VERDICT: PASS**

- The wording and six theorem receipts agree. SUM₇, SUM₉ and the ripple adder are axiom-free. The 22-gate SUM₁₅ proof covers all 32,768 inputs compositionally and uses only `propext`. The gate counts are achievable upper bounds. ISTS reconstruction explicitly requires equal-length bit slices, permits arbitrary activation lists and uses `[propext, Quot.sound]`. Flip count equals Hamming distance with `[propext]` only.
- A read-only rerun reproduced every JSON field except the variable build time. The arithmetic-operation reductions were **4.53×** for clustered INT4 (`33,007/7,289`), **3.22×** for clustered Z31 (`23,493/7,300`) and **1.84×** for IID (`32,486/17,608`), with **0/4,096 oracle mismatches in each case**. These are synthetic rows checked against one seeded activation vector. The ratios include table partial-sum additions and exclude table construction and lookup costs. They establish no wall-clock speedup.

### Candidate 4 — `stanley-diam6-core-lean4`

**VERDICT: PASS**

- **10/10 named results** match the axiom log. Nine use `[propext, Classical.choice, Quot.sound]`. `central_recovery_unbalanced` uses `[propext, Quot.sound]`. The log includes linter warnings.
- The header accurately limits the formalisation to **five core algebraic results** attributed to PR #1081. Central recovery explicitly assumes the matching branch tag `hval_lead` and the stated algebraic hypotheses. Graph-theoretic extraction and the bridge to the central-star recurrence remain outside the proof.

Across all four candidates, the on-disk Lean source SHA-256 matched its corresponding receipt. I found **zero executable uses of `sorry`, `native_decide` or `bv_decide`**. Lean and Vivado verification above uses the supplied receipts.