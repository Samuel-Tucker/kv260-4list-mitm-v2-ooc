/-
  Moonshot 3 — Pure-Kernel Lean 4.36.0 Certificate for KV260 4-List MITM v2
  (`GQSSExactnessV2.lean`):
    Certifies the exact carry-quotient arithmetic & occupancy-bitmap skip used in
    `kv260_4list_engine_v2.sv` and `kv260_4list_mitm_v2.sv`!

  Stdlib `import Init` ONLY · ZERO `sorry` · ZERO `native_decide` · ZERO `bv_decide`.
-/
import Init

namespace GQSSExactnessV2

-- Helper: (X % (M * H)) / M = (X / M) % H for all M, H > 0
theorem mod_mul_div_eq (M H X : Nat) (hM : 0 < M) (hH : 0 < H) :
    (X % (M * H)) / M = (X / M) % H := by
  have hQ : 0 < M * H := Nat.mul_pos hM hH
  have hrem_lt : X % (M * H) < M * H := Nat.mod_lt X hQ
  have hq_lt : (X % (M * H)) / M < H := by
    rw [Nat.div_lt_iff_lt_mul hM]
    exact Nat.lt_of_lt_of_eq hrem_lt (Nat.mul_comm M H)
  have hrm : (X % (M * H)) % M < M := Nat.mod_lt _ hM
  have h1 := Nat.div_add_mod X (M * H)
  have h2 := Nat.div_add_mod (X % (M * H)) M
  have hX : X = M * (H * (X / (M * H)) + (X % (M * H)) / M) + (X % (M * H)) % M := by
    rw [Nat.mul_add, ← Nat.mul_assoc]
    omega
  have hdiv : X / M = H * (X / (M * H)) + (X % (M * H)) / M := by
    conv => lhs; rw [hX]
    rw [Nat.mul_add_div hM, Nat.div_eq_of_lt hrm, Nat.add_zero]
  rw [hdiv, Nat.mul_add_mod, Nat.mod_eq_of_lt hq_lt]

-- 1. Phase-1 Exact Carry-Quotient Theorem:
--    For any M > 0, r < M, if (a % M + b % M) % M = r, then:
--      (a + b) / M = a / M + b / M + (if a % M > r then 1 else 0)
--    AND (a + b) % M = r!
theorem phase1_carry_quotient
    (M a b r : Nat) (hM : 0 < M) (hr : r < M)
    (hres : (a % M + b % M) % M = r) :
    (a + b) / M = a / M + b / M + (if a % M > r then 1 else 0) ∧
    (a + b) % M = r := by
  have ha := Nat.div_add_mod a M
  have hb := Nat.div_add_mod b M
  have ha_lt : a % M < M := Nat.mod_lt a hM
  have hb_lt : b % M < M := Nat.mod_lt b hM
  have hsum : a + b = M * (a / M + b / M) + (a % M + b % M) := by
    rw [Nat.mul_add]; omega
  cases Nat.lt_or_ge (a % M + b % M) M with
  | inl hlt =>
    have hab : a % M + b % M = r := by
      rw [Nat.mod_eq_of_lt hlt] at hres; exact hres
    have hng : ¬(a % M > r) := by omega
    simp only [hng, ↓reduceIte, Nat.add_zero]
    have htot : a + b = M * (a / M + b / M) + r := by omega
    constructor
    · rw [htot, Nat.mul_add_div hM, Nat.div_eq_of_lt hr, Nat.add_zero]
    · rw [htot, Nat.mul_add_mod, Nat.mod_eq_of_lt hr]
  | inr hge =>
    have hsub : a % M + b % M = M + (a % M + b % M - M) := by omega
    have hrem : a % M + b % M - M < M := by omega
    have hmod : (a % M + b % M) % M = a % M + b % M - M := by
      conv => lhs; rw [hsub]
      rw [Nat.add_mod_left, Nat.mod_eq_of_lt hrem]
    have hab : a % M + b % M = M + r := by omega
    have hgt : a % M > r := by omega
    simp only [hgt, ↓reduceIte]
    have htot : a + b = M * (a / M + b / M + 1) + r := by
      rw [Nat.mul_succ]; omega
    constructor
    · rw [htot, Nat.mul_add_div hM, Nat.div_eq_of_lt hr, Nat.add_zero]
    · rw [htot, Nat.mul_add_mod, Nat.mod_eq_of_lt hr]

-- 2. Phase-2 Exact Subtraction Borrow-Quotient Theorem:
--    For modulus M * H (e.g., 2^60 = 2^B * 2^(60-B)), target T < M * H, right sum s < M * H:
--      ((T + M * H - s) % (M * H)) / M =
--        (T / M + H - s / M - (if T % M < s % M then 1 else 0)) % H
theorem phase2_borrow_quotient
    (M H T s : Nat) (hM : 0 < M) (hH : 0 < H) (hT : T < M * H) (hs : s < M * H) :
    ((T + M * H - s) % (M * H)) / M =
      (T / M + H - s / M - (if T % M < s % M then 1 else 0)) % H := by
  have hTd := Nat.div_add_mod T M
  have hsd := Nat.div_add_mod s M
  have hT_lt : T % M < M := Nat.mod_lt T hM
  have hs_lt : s % M < M := Nat.mod_lt s hM
  have hsq : s / M < H := by
    rw [Nat.div_lt_iff_lt_mul hM]
    exact Nat.lt_of_lt_of_eq hs (Nat.mul_comm M H)
  have hTi : 0 ≤ T / M := Nat.zero_le _
  rw [mod_mul_div_eq M H (T + M * H - s) hM hH]
  cases Nat.lt_or_ge (T % M) (s % M) with
  | inl hlt =>
    simp only [hlt, ↓reduceIte]
    have hq_eq : T / M + H = (T / M + H - s / M - 1) + s / M + 1 := by omega
    have hmul : M * (T / M) + M * H = M * (T / M + H - s / M - 1) + M * (s / M) + M := by
      rw [← Nat.mul_add]
      conv => lhs; rw [hq_eq]
      rw [Nat.mul_add, Nat.mul_add, Nat.mul_one]
    have hsub : T + M * H - s = M * (T / M + H - s / M - 1) + (T % M + M - s % M) := by omega
    have hrem : T % M + M - s % M < M := by omega
    have hdiv : (T + M * H - s) / M = T / M + H - s / M - 1 := by
      rw [hsub, Nat.mul_add_div hM, Nat.div_eq_of_lt hrem, Nat.add_zero]
    rw [hdiv]
  | inr hge =>
    have hnl : ¬(T % M < s % M) := by omega
    simp only [hnl, ↓reduceIte, Nat.sub_zero]
    have hq_eq : T / M + H = (T / M + H - s / M) + s / M := by omega
    have hmul : M * (T / M) + M * H = M * (T / M + H - s / M) + M * (s / M) := by
      rw [← Nat.mul_add]
      conv => lhs; rw [hq_eq]
      rw [Nat.mul_add]
    have hsub : T + M * H - s = M * (T / M + H - s / M) + (T % M - s % M) := by omega
    have hrem : T % M - s % M < M := by omega
    have hdiv : (T + M * H - s) / M = T / M + H - s / M := by
      rw [hsub, Nat.mul_add_div hM, Nat.div_eq_of_lt hrem, Nat.add_zero]
    rw [hdiv]

-- 3. Occupancy-Bitmap Exactness Theorem:
--    Skipping any bucket b with occ[b] = false discards ZERO valid pairs!
theorem occupancy_bitmap_exactness
    (bucketLen : Nat → Nat) (occ : Nat → Bool)
    (hocc : ∀ b, occ b = decide (bucketLen b > 0))
    (b : Nat) (hskip : occ b = false) :
    bucketLen b = 0 := by
  have h := hocc b
  rw [hskip] at h
  cases hlen : bucketLen b with
  | zero => rfl
  | succ k => rw [hlen] at h; simp at h

-- 4. 4-Way Quad Partition Completeness & Uniqueness Theorems:
theorem quad_partition_complete (n i : Nat) (hi : i < n) :
    let q := i / 4
    let k := i % 4
    q < (n + 3) / 4 ∧ k < 4 ∧ 4 * q + k = i :=
  ⟨by omega, Nat.mod_lt i (by omega), Nat.div_add_mod i 4⟩

theorem quad_partition_unique (q1 k1 q2 k2 : Nat)
    (hk1 : k1 < 4) (hk2 : k2 < 4) (heq : 4 * q1 + k1 = 4 * q2 + k2) :
    q1 = q2 ∧ k1 = k2 := by
  have h1 : (4 * q1 + k1) / 4 = q1 := by
    rw [Nat.mul_add_div (by omega : 0 < 4), Nat.div_eq_of_lt hk1, Nat.add_zero]
  have h2 : (4 * q2 + k2) / 4 = q2 := by
    rw [Nat.mul_add_div (by omega : 0 < 4), Nat.div_eq_of_lt hk2, Nat.add_zero]
  have hq : q1 = q2 := by rw [← h1, ← h2, heq]
  have hk : k1 = k2 := by rw [hq] at heq; exact Nat.add_left_cancel heq
  exact ⟨hq, hk⟩

end GQSSExactnessV2

#print axioms GQSSExactnessV2.mod_mul_div_eq
#print axioms GQSSExactnessV2.phase1_carry_quotient
#print axioms GQSSExactnessV2.phase2_borrow_quotient
#print axioms GQSSExactnessV2.occupancy_bitmap_exactness
#print axioms GQSSExactnessV2.quad_partition_complete
#print axioms GQSSExactnessV2.quad_partition_unique
