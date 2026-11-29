#!/usr/bin/env python3
"""Verify live KV260 v2.1 silicon receipts, STA timing, DRC, and energy ratios."""
import json, re
from pathlib import Path

ROOT = Path(__file__).resolve().parent

def main():
    r = json.loads((ROOT / "live_kv260_v2_receipt.json").read_text())
    assert r["all_ok"] is True
    assert r["magic"] == "0x344C4D32" and r["cap"] == "0x0C060E0B"
    assert r["brute_parity"] == "40/40"
    assert r["axi_fix2_busy_drops"] == 4 and r["axi_fix3_mirrors"] == 0
    assert r["pl_mhz"] < r["vivado_sta"]["sta_clk_pl_0_mhz"], "live clock exceeds STA!"

    expected = {28: 15882269124038, 29: 5679667386578, 30: 51117006479209, 31: 460053058312883}
    for row in r["witnesses"]:
        n = row["n"]
        assert row["exact"] is True and row["ovf"] == 0 and row["sol_count"] == 1
        assert row["num_residues"] == 16384 and row["key_lex"] == expected[n]

    st = r["n31_steady_3run"]
    assert st["total_ina260_samples"] == 120
    j_kv = st["mean_w"] * (r["witnesses"][-1]["hw_ms"] / 1000.0)
    r5090 = json.loads((ROOT / "ref_rtx5090_4list_power.json").read_text())["runs"][0]
    j_5090 = r5090["j_per_solve_kern"]
    ratio = j_5090 / j_kv
    assert abs(j_kv - 0.6144) < 0.0005 and abs(ratio - 2.087) < 0.002

    timing = (ROOT / "timing_summary.rpt").read_text()
    assert "All user specified timing constraints are met." in timing
    assert "177.778" in timing and "0.178" in timing
    drc = (ROOT / "drc.rpt").read_text()
    assert "Error" not in drc and "Critical Warning" not in drc

    print(f"PASS live_silicon_v2_1: 40/40 brute + 4/4 n=28..31 (16384 res, ovf=0), "
          f"STA 177.778MHz (+0.178ns WNS, 0 DRC err) > live {r['pl_mhz']}MHz, "
          f"n=31 K26 SOM {j_kv:.4f} J (@{st['mean_w']:.4f} W, 120 INA260 samples) vs RTX 5090 {j_5090:.4f} J = {ratio:.3f}x!")

if __name__ == "__main__":
    main()
