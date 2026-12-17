/-
The proof obligations of the port, for behaviours without failures
(`maxFailures = 0`): `Safety`, `NeverForks` and `Refines`.

`ordering` is always a chosen prefix of some view's log. Each step either
keeps it or replaces it by the committed prefix of a leader, which is also
chosen; chosen prefixes are prefix-comparable, so the ordering only grows.
-/

import VsrTla.Proofs.Actions

set_option linter.unusedSectionVars false

namespace VsrTla

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-- The invariant on whole states: `Inv`, and `ordering` is a chosen prefix. -/
def FullInv (s : State c Cmd) : Prop :=
  ∃ VL, Inv s.toSys VL ∧ ∃ w k, Chosen s.toSys VL w k ∧ s.ordering = (VL w).take k

theorem chosen_nodup {s : Sys c Cmd} {VL : Nat → List Cmd} (h : Inv s VL) {w k : Nat}
    (hch : Chosen s VL w k) : ((VL w).take k).Nodup := by
  rcases hch with rfl | ⟨hs, _, _⟩
  · simp
  · exact (List.take_sublist k _).nodup (h.started_nodup w hs)

/-- The ordering `VRNextExt` may move to is a chosen prefix. -/
theorem mayBeNewOrdering_chosen {s : Sys c Cmd} {VL : Nat → List Cmd} (h : Inv s VL) :
    ∃ w k, Chosen s VL w k ∧ mayBeNewOrdering s.procs = (VL w).take k := by
  obtain ⟨w, hch, heq⟩ := committed_eq_chosen h (leaderOf c (latestActiveViewNum s.procs))
  exact ⟨w, _, hch, heq⟩

/-- What a step does to `ordering`, given the invariant before and after it. -/
theorem ordering_step {s s' : State c Cmd} {VL VL' : Nat → List Cmd} {p : Fin c.numProcesses}
    {new : List (Msg Cmd)} (hf : Frame s.toSys s'.toSys VL VL' p new) (h' : Inv s'.toSys VL')
    {w k : Nat} (hch : Chosen s.toSys VL w k) (hord : s.ordering = (VL w).take k) :
    let next := mayBeNewOrdering s'.procs
    (s.ordering <+: next ∨ next <+: s.ordering) ∧ next.Nodup ∧
      Chosen s'.toSys VL' w k ∧ s.ordering = (VL' w).take k ∧
      ∃ w' k', Chosen s'.toSys VL' w' k' ∧ next = (VL' w').take k' := by
  obtain ⟨w', k', hch', hnext⟩ := mayBeNewOrdering_chosen h'
  have hord' : s.ordering = (VL' w).take k := by rw [hf.take_eq hch]; exact hord
  have hchs := hf.chosen hch
  refine ⟨?_, ?_, hchs, hord', w', k', hch', hnext⟩
  · show s.ordering <+: mayBeNewOrdering s'.procs ∨ mayBeNewOrdering s'.procs <+: s.ordering
    rw [hord', hnext]
    exact chosen_comparable h' hchs hch'
  · show (mayBeNewOrdering s'.procs).Nodup
    rw [hnext]
    exact chosen_nodup h' hch'

theorem fullInv_init {s : State c Cmd} (h : Init s) : FullInv s :=
  ⟨fun _ => [], inv_init h, 0, 0, Or.inl rfl, by rw [h.2.2]; rfl⟩

theorem fullInv_step (h0 : c.maxFailures = 0) {s s' : State c Cmd} (h : FullInv s)
    (hstep : ExtNext s s') : FullInv s' := by
  obtain ⟨VL, hinv, w, k, hch, hord⟩ := h
  obtain ⟨hnext, hbranch⟩ := hstep
  obtain ⟨VL', p, new, hf, hinv'⟩ := inv_step h0 hinv hnext
  obtain ⟨_, _, hchs, hord', w', k', hch', hnew⟩ := ordering_step hf hinv' hch hord
  refine ⟨VL', hinv', ?_⟩
  rcases hbranch with ⟨_, hif⟩ | ⟨_, hsame⟩
  · split at hif
    · exact ⟨w', k', hch', hif.trans hnew⟩
    · exact ⟨w, k, hchs, hif.trans hord'⟩
  · exact ⟨w, k, hchs, hsame.trans hord'⟩

theorem reachable_fullInv (h0 : c.maxFailures = 0) {s : State c Cmd} (h : Reachable s) :
    FullInv s := by
  induction h with
  | init h => exact fullInv_init h
  | step _ hstep ih => exact fullInv_step h0 ih hstep

/-! ## The proof obligations -/

theorem safety_of_no_failures (h0 : c.maxFailures = 0) : Safety c Cmd := by
  intro s hs
  obtain ⟨VL, hinv, _⟩ := reachable_fullInv h0 hs
  refine ⟨?_, inv_prefixLogConsistency hinv, inv_viewNumCommitNumInv hinv⟩
  intro p
  obtain ⟨hv, hlav, hn⟩ := reachable_typeOK_bounds hs p
  exact ⟨hv, hlav, inv_log_nodup hinv p, hn⟩

theorem neverForks_of_no_failures (h0 : c.maxFailures = 0) : NeverForks c Cmd := by
  intro s s' hs hstep
  obtain ⟨VL, hinv, w, k, hch, hord⟩ := reachable_fullInv h0 hs
  obtain ⟨VL', p, new, hf, hinv'⟩ := inv_step h0 hinv hstep.1
  obtain ⟨hcmp, _⟩ := ordering_step hf hinv' hch hord
  intro _ hnlt
  rcases hcmp with hpre | hpre
  · exact List.prefix_of_prefix_length_le (prefix_self _) hpre (by omega)
  · exact hpre

theorem refines_of_no_failures (h0 : c.maxFailures = 0) : Refines c Cmd := by
  refine ⟨fun s h => init_refines s h, ?_⟩
  intro s s' hs hstep
  obtain ⟨VL, hinv, w, k, hch, hord⟩ := reachable_fullInv h0 hs
  obtain ⟨VL', p, new, hf, hinv'⟩ := inv_step h0 hinv hstep.1
  obtain ⟨hcmp, hnd, _⟩ := ordering_step hf hinv' hch hord
  rcases hstep.2 with ⟨_, hif⟩ | ⟨_, hsame⟩
  · split at hif
    · rename_i hlt
      left
      -- The ordering grows by the leader's newly committed entries.
      have hpre : s.ordering <+: mayBeNewOrdering s'.procs := by
        rcases hcmp with hpre | hpre
        · exact hpre
        · have := hpre.length_le
          omega
      have hsplit : mayBeNewOrdering s'.procs =
          s.ordering ++ (mayBeNewOrdering s'.procs).drop s.ordering.length := by
        conv => lhs; rw [← List.take_append_drop s.ordering.length (mayBeNewOrdering s'.procs)]
        rw [take_length_of_prefix hpre]
      rw [hsplit] at hnd
      obtain ⟨_, hbnd, hdisj⟩ := List.nodup_append.mp hnd
      refine ⟨(mayBeNewOrdering s'.procs).drop s.ordering.length, ?_, hbnd, ?_, ?_⟩
      · intro he
        have := congrArg List.length he
        simp only [List.length_drop, List.length_nil] at this
        omega
      · intro cmd hb ho
        exact hdisj cmd ho cmd hb rfl
      · rw [hif]
        exact hsplit
    · exact Or.inr hif
  · exact Or.inr hsame

end VsrTla
