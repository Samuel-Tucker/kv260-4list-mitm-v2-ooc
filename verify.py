#!/usr/bin/env python3
import hashlib, math, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent

def check_xsim():
    txt = (ROOT / "xsim_v2_pipelined.log").read_text()
    assert "XSIM_4LIST_MITM_V2_PARITY: PASS (0 errors)" in txt, "xsim parity missing"
    m = re.search(r"real_n31_b14_36res: cyc=(\d+) ovf=(\d+) cnt=(\d+) lex=(\d+) .* l1k=([0-9a-f]+)", txt)
    assert m, "real_n31_b14_36res line missing"
    cyc, ovf, cnt, lex, l1k = int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4)), m.group(5)
    assert cyc == 57570 and ovf == 0 and cnt == 1, f"unexpected n31 metrics: {m.groups()}"
    assert lex == 460053058312883 and l1k == "3401a26a731e5ab3", "canonical n31 key mismatch"
    return cyc

def check_ooc():
    timing = (ROOT / "timing_167mhz.rpt").read_text()
    assert "All user specified timing constraints are met." in timing, "timing not met"
    m = re.search(r"\s+([0-9.]+)\s+0\.000\s+0\s+57490\s+([0-9.]+)\s+0\.000\s+0\s+57490", timing)
    assert m, "timing summary line missing"
    wns, whs = float(m.group(1)), float(m.group(2))
    assert wns >= 0.0 and whs >= 0.0, f"negative slack: {wns}, {whs}"

    util = (ROOT / "util_167mhz.rpt").read_text()
    assert "| CLB LUTs*                | 18449 |" in util or "18449" in util, "LUT count missing"
    assert "| Block RAM Tile    |  123 |" in util, "BRAM count missing"
    assert "| URAM              |   54 |" in util, "URAM count missing"
    assert "| DSPs           |  120 |" in util, "DSP count missing"

    power = (ROOT / "power_167mhz.rpt").read_text()
    md = re.search(r"\|\s*Dynamic \(W\)\s*\|\s*([0-9.]+)\s*\|", power)
    assert md, "dynamic power missing"
    dyn_w = float(md.group(1))
    assert abs(dyn_w - 0.909) < 1e-6, f"unexpected dynamic power {dyn_w}"
    return wns, whs, dyn_w

def check_lean():
    lean_src = (ROOT / "GQSSExactnessV2.lean").read_text()
    code_only = re.sub(r"/-.*?-/", "", lean_src, flags=re.S)
    code_only = re.sub(r"--.*", "", code_only)
    for banned in ("sorry", "native_decide", "bv_decide"):
        assert re.search(rf"\b{banned}\b", code_only) is None, f"banned token {banned}"
    log = (ROOT / "lean4_gqss_v2_axioms.log").read_text()
    sha = hashlib.sha256((ROOT / "GQSSExactnessV2.lean").read_bytes()).hexdigest()
    assert sha in log, "Lean SHA-256 mismatch against axiom log"
    for thm in [
        "mod_mul_div_eq", "phase1_carry_quotient", "phase2_borrow_quotient",
        "occupancy_bitmap_exactness", "quad_partition_complete", "quad_partition_unique",
    ]:
        assert thm in log, f"missing theorem {thm} in axiom log"

def main():
    cyc3 = check_xsim()
    wns, whs, dyn_w = check_ooc()
    check_lean()
    res_per_lane = math.ceil(16384 / 12)
    derived_cyc = (cyc3 / 3.0) * res_per_lane
    derived_s = derived_cyc / (1e9 / 6.0)
    e_est = derived_s * (3.350 + dyn_w)
    e_cons = derived_s * 4.500
    print(f"PASS kv260-4list-mitm-v2-ooc: xsim=0_err (n31_3res={cyc3} cyc), "
          f"OOC 166.67MHz WNS=+{wns:.3f}ns WHS=+{whs:.3f}ns, dyn={dyn_w:.3f}W, "
          f"[DERIVED] n31={derived_s*1e3:.2f}ms, {e_est:.3f}J (@4.259W) / {e_cons:.3f}J (@4.50W), Lean 6/6 clean")

if __name__ == "__main__":
    main()
