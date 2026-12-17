/-
The safety properties of `SPECIFICATION.md` §9, for every behaviour, with
replicas crashing and restarting from disk (§8): S1 Agreement, S2 Survival,
S3 Quorum, S4 One history per view, I2/I6 with duplicate-free logs, and M1/M2 for
every step.
-/

import Vrr.Actions

set_option linter.unusedSectionVars false

namespace Vrr

open VsrTla (card take_eq_of_prefix prefix_comparable nodup_eraseDups
  length_le_of_nodup_subset)

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-- Every reachable state satisfies the invariant. -/
theorem reachable_inv {s : Sys c Cmd} (h : Reachable s) : ∃ VL, Inv s VL := by
  induction h with
  | init hi => exact ⟨_, inv_init hi⟩
  | step _ hnext ih =>
    obtain ⟨VL, hinv⟩ := ih
    obtain ⟨p, hstep | hstep⟩ := hnext
    · obtain ⟨VL', _, _, hinv'⟩ := inv_step hinv hstep
      exact ⟨VL', hinv'⟩
    · exact ⟨VL, inv_restart hinv hstep⟩

theorem ReachableNoCrash.reachable {s : Sys c Cmd} (h : ReachableNoCrash s) : Reachable s := by
  induction h with
  | init hi => exact .init hi
  | step _ hnext ih =>
    obtain ⟨p, hstep⟩ := hnext
    exact .step ih ⟨p, Or.inl hstep⟩

section props

variable {s : Sys c Cmd} {VL : Nat → List Cmd}

theorem inv_oneHistory (h : Inv s VL) : OneHistory s := by
  refine ⟨?_, ?_⟩
  · intro v L k L' k' h₁ h₂
    obtain ⟨_, _, huniq, _⟩ := h.msg_inv _ h₁
    obtain ⟨e₁, e₂⟩ := huniq _ _ h₂
    exact ⟨e₁.symm, e₂.symm⟩
  · intro v cmd n k cmd' k' h₁ h₂
    obtain ⟨_, _, _, hget₁, _⟩ := h.msg_inv _ h₁
    obtain ⟨_, _, _, hget₂, _⟩ := h.msg_inv _ h₂
    rw [hget₁] at hget₂
    exact Option.some.inj hget₂

theorem inv_wellFormed (h : Inv s VL) : WellFormed s := by
  intro p
  obtain ⟨L, hsl, _⟩ := h.start_log p
  exact ⟨h.commit_le p, h.lnv_le_view p, (h.normal_iff p).mp,
    (h.log_prefix p).sublist.nodup (h.started_nodup _ (startLog_started hsl))⟩

/-- The replicas whose log holds a given prefix. -/
def holders (s : Sys c Cmd) (A : List Cmd) : List (Replica c) :=
  (replicas c).filter fun q => decide (A <+: (s.procs q).log)

theorem inv_quorum (h : Inv s VL) : Quorum s := by
  intro a
  obtain ⟨w, _, hch, hca⟩ := committed_eq_chosen h a
  let A := committed (s.procs a)
  have hnd : (holders s A).Nodup := (List.nodup_finRange _).filter _
  have hmem : ∀ q, A <+: (s.procs q).log → q ∈ holders s A := fun q hq =>
    List.mem_filter.mpr ⟨List.mem_finRange q, by simpa using hq⟩
  refine ⟨holders s A, hnd, ?_, fun b hb => by simpa using (List.mem_filter.mp hb).2⟩
  rcases hch with hk | ⟨hstarted, hk, hacks⟩
  · -- Nothing is committed: every replica holds it.
    have hA : A = [] := by
      show (s.procs a).log.take (s.procs a).commitNum = []
      rw [hk]
      rfl
    have hall : holders s A = replicas c := by
      unfold holders
      rw [List.filter_eq_self]
      intro q _
      simp [hA]
    rw [hall]
    rw [replicas, List.length_finRange, Config.n]
    omega
  · -- The primary of `w` and the `f` backups that acknowledged the prefix hold it.
    have hAeq : A = (VL w).take (s.procs a).commitNum := hca
    let P := (primary c w).val :: (ackers s w (s.procs a).commitNum (primary c w).val).eraseDups
    have hPnd : P.Nodup := by
      refine List.nodup_cons.mpr ⟨fun hm => ?_, nodup_eraseDups _⟩
      obtain ⟨_, _, _, hne⟩ := mem_ackers.mp (List.mem_eraseDups.mp hm)
      exact hne rfl
    have hsub : ∀ x ∈ P, x ∈ (holders s A).map Fin.val := by
      intro x hx
      rcases List.mem_cons.mp hx with rfl | hx
      · refine List.mem_map.mpr ⟨primary c w, hmem _ ?_, rfl⟩
        rw [hAeq]
        refine chosen_in_log h (Or.inr ⟨hstarted, hk, hacks⟩) _
          (h.leader_started _ _ hstarted rfl) ?_
        intro e
        rw [h.leader_log _ (e ▸ rfl)]
        rw [← e]
        exact hk
      · obtain ⟨n, hok, hkn, _⟩ := mem_ackers.mp (List.mem_eraseDups.mp hx)
        obtain ⟨q, rfl, _, _, hwl, hlog⟩ := h.msg_inv _ hok
        refine List.mem_map.mpr ⟨q, hmem _ ?_, rfl⟩
        rw [hAeq]
        exact chosen_in_log h (Or.inr ⟨hstarted, hk, hacks⟩) q hwl
          (fun e => Nat.le_trans hkn (hlog e.symm))
    have := length_le_of_nodup_subset hPnd
      (VsrTla.nodup_map_of_inj hnd (fun _ _ _ _ e => Fin.ext e)) hsub
    simp only [List.length_map, List.length_cons, P] at this
    have : (ackers s w (s.procs a).commitNum (primary c w).val).eraseDups.length ≥ c.f := hacks
    omega

end props

/-! ## The properties of §9 -/

theorem agreement {s : Sys c Cmd} (h : Reachable s) : Agreement s := by
  obtain ⟨VL, hinv⟩ := reachable_inv h
  exact inv_agreement hinv

theorem survival {s : Sys c Cmd} (h : Reachable s) : Survival s := by
  obtain ⟨VL, hinv⟩ := reachable_inv h
  exact inv_survival hinv

theorem quorum {s : Sys c Cmd} (h : Reachable s) : Quorum s := by
  obtain ⟨VL, hinv⟩ := reachable_inv h
  exact inv_quorum hinv

theorem oneHistory {s : Sys c Cmd} (h : Reachable s) : OneHistory s := by
  obtain ⟨VL, hinv⟩ := reachable_inv h
  exact inv_oneHistory hinv

theorem wellFormed {s : Sys c Cmd} (h : Reachable s) : WellFormed s := by
  obtain ⟨VL, hinv⟩ := reachable_inv h
  exact inv_wellFormed hinv

/-- Of two prefix-comparable lists, the shorter is a prefix of the longer. -/
theorem prefix_of_comparable {α : Type} {A B : List α} (h : A <+: B ∨ B <+: A)
    (hlen : A.length ≤ B.length) : A <+: B := by
  rcases h with h | h
  · exact h
  · rw [h.eq_of_length (Nat.le_antisymm h.length_le hlen)]
    exact VsrTla.prefix_self _

/-- M1, M2: every step keeps views and committed prefixes growing. -/
theorem monotone {s s' : Sys c Cmd} (h : Reachable s) (hstep : Next s s') : Monotone s s' := by
  obtain ⟨VL, hinv⟩ := reachable_inv h
  obtain ⟨p, hstep | hstep⟩ := hstep
  · obtain ⟨VL', _, hf, hinv'⟩ := inv_step hinv hstep
    intro q
    have pr := hf.procs_progress q
    refine ⟨pr.view, pr.commit, ?_⟩
    obtain ⟨w, _, hch, hca⟩ := committed_eq_chosen hinv q
    obtain ⟨w', _, hch', hca'⟩ := committed_eq_chosen hinv' q
    rw [hca, hca', ← hf.take_eq hch]
    apply prefix_of_comparable (chosen_comparable hinv' (hf.chosen hch) hch')
    rw [chosen_take_length (hf.chosen hch), chosen_take_length hch']
    exact pr.commit
  · obtain ⟨_, hps, _⟩ := hstep
    intro q
    rw [hps]
    exact ⟨Nat.le_refl _, Nat.le_refl _, VsrTla.prefix_self _⟩

end Vrr
