/-
Each step other than a crash preserves the invariant: the step establishes
it for the replica that acts and for the messages it sends, and
`inv_of_frame` does the rest.
-/

import Vrr.Frame

set_option linter.unusedSectionVars false

namespace Vrr

open VsrTla (card update take_eq_of_prefix take_length_of_prefix prefix_self
  prefix_concat_of_getElem?)

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Helpers -/

theorem procs_of_update {s s' : Sys c Cmd} {p : Replica c} {ps' : ProcState Cmd}
    (hps : s'.procs = update s.procs p ps') :
    s'.procs p = ps' ∧ ∀ q, q ≠ p → s'.procs q = s.procs q :=
  ⟨by rw [hps]; simp [update], fun q hq => by rw [hps]; simp [update, hq]⟩

theorem mem_single_msg {m x : Msg Cmd} (h : m ∈ [x]) : m = x := List.mem_singleton.mp h

theorem foldl_max_cases (l : List Nat) (a : Nat) : l.foldl max a = a ∨ l.foldl max a ∈ l := by
  induction l generalizing a with
  | nil => exact Or.inl rfl
  | cons y ys ih =>
    simp only [List.foldl_cons, List.mem_cons]
    rcases ih (max a y) with h | h
    · rw [h]
      rcases Nat.le_total a y with hle | hle
      · exact Or.inr (Or.inl (Nat.max_eq_right hle))
      · exact Or.inl (Nat.max_eq_left hle)
    · exact Or.inr (Or.inr h)

theorem le_foldl_max_init (l : List Nat) (a : Nat) : a ≤ l.foldl max a := by
  induction l generalizing a with
  | nil => exact Nat.le_refl _
  | cons y ys ih => exact Nat.le_trans (Nat.le_max_left a y) (ih _)

theorem le_foldl_max {l : List Nat} {x : Nat} (hx : x ∈ l) (a : Nat) : x ≤ l.foldl max a := by
  induction l generalizing a with
  | nil => cases hx
  | cons y ys ih =>
    rcases List.mem_cons.mp hx with rfl | hx
    · exact Nat.le_trans (Nat.le_max_right a x) (le_foldl_max_init _ _)
    · exact ih hx _

/-- A frame for a step that leaves the view logs alone and starts no view. -/
theorem frame_same {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Replica c}
    {new : List (Msg Cmd)} {ps' : ProcState Cmd}
    (hself : s'.procs p = ps') (hother : ∀ q, q ≠ p → s'.procs q = s.procs q)
    (hms : s'.msgs = s.msgs ++ new) (hprog : Progress (s.procs p) ps')
    (hok : ∀ v n q, Msg.prepareOk v n q ∈ new → q = p.val ∧ (s.procs p).viewNum ≤ v)
    (hsv : ∀ v L k, Msg.startView v L k ∉ new)
    (hdvc : ∀ v L lnv k q, Msg.doViewChange v L lnv k q ∉ new) :
    Frame s s' VL VL p new where
  msgs := hms
  other := hother
  progress := by rw [hself]; exact hprog
  vl_grow := fun _ _ => prefix_self _
  vl_change := fun _ h => absurd rfl h
  new_ok := hok
  new_sv := fun v L k h => absurd h (hsv v L k)
  new_dvc := fun v L lnv k q h => absurd h (hdvc v L lnv k q)

/-- The invariant holds after a step, with view logs `VL'` related to the old ones by a frame. -/
def StepInv (s s' : Sys c Cmd) (VL : Nat → List Cmd) (p : Replica c) : Prop :=
  ∃ VL' new, Frame s s' VL VL' p new ∧ Inv s' VL'

/-- When the view logs stay and no view starts, duplicate-free view logs carry over. -/
theorem nodup_same {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Replica c}
    {new : List (Msg Cmd)} (hf : Frame s s' VL VL p new) (h : Inv s VL)
    (hsv : ∀ v L k, Msg.startView v L k ∉ new) : ∀ v, Started s' v → (VL v).Nodup := by
  intro v hs
  rcases hf.started_cases hs with hs | ⟨L, k, hm⟩
  · exact h.started_nodup v hs
  · exact absurd hm (hsv v L k)

/-- A step that changes no replica and sends one message of no consequence for the rest. -/
theorem step_unchanged {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Replica c} {x : Msg Cmd}
    (h : Inv s VL) (hps : s'.procs = s.procs) (hms : s'.msgs = s.msgs ++ [x])
    (hxok : ∀ v n q, x ≠ Msg.prepareOk v n q) (hxsv : ∀ v L k, x ≠ Msg.startView v L k)
    (hxdvc : ∀ v L lnv k q, x ≠ Msg.doViewChange v L lnv k q)
    (hx : Frame s s' VL VL p [x] → MsgInv s' VL x) : StepInv s s' VL p := by
  have hsv : ∀ v L k, Msg.startView v L k ∉ [x] := fun v L k hm => hxsv v L k (mem_single_msg hm).symm
  have hf : Frame s s' VL VL p [x] :=
    frame_same (congrFun hps p) (fun q _ => congrFun hps q) hms (Progress.refl _)
      (fun v n q hm => absurd (mem_single_msg hm).symm (hxok v n q)) hsv
      (fun v L lnv k q hm => hxdvc v L lnv k q (mem_single_msg hm).symm)
  have hfacts : ProcFacts s' VL p :=
    hf.procFacts_of_eq h (congrFun hps p) (fun _ _ hne => absurd rfl hne)
      (fun v L lnv k hm => hxdvc v L lnv k _ (mem_single_msg hm).symm)
      (fun v L k hm => absurd hm (hsv v L k))
  refine ⟨VL, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv)⟩
  intro m hm
  rw [mem_single_msg hm]
  exact hx hf

section steps

variable {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Replica c}

/-! ## Normal operation -/

theorem step_clientRequest (h : Inv s VL) (hstep : clientRequest p s s') : StepInv s s' VL p := by
  obtain ⟨hn, hl, cmd, hcmd, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hl' : primary c (s.procs p).viewNum = p := hl
  have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := hp.normal_iff.mp hn
  have hlog : (s.procs p).log = VL (s.procs p).viewNum := by
    rw [← hlnv]
    exact hp.leader_log (by rw [hlnv]; exact hl')
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hstarted : Started s (s.procs p).viewNum := hlnv ▸ startLog_started hsl
  obtain ⟨VL', hVLv, hVLu⟩ : ∃ VL' : Nat → List Cmd,
      VL' (s.procs p).viewNum = VL (s.procs p).viewNum ++ [cmd] ∧
        ∀ u, u ≠ (s.procs p).viewNum → VL' u = VL u :=
    ⟨update VL (s.procs p).viewNum (VL (s.procs p).viewNum ++ [cmd]), by simp [update],
      fun u hu => by simp [update, hu]⟩
  have hf : Frame s s' VL VL' p
      [.prepare (s.procs p).viewNum cmd ((s.procs p).log.length + 1) (s.procs p).commitNum] := {
    msgs := hms
    other := hother
    progress := by
      rw [hself]
      exact ⟨Nat.le_refl _, Nat.le_refl _, fun _ => List.prefix_append _ _, Nat.le_refl _⟩
    vl_grow := by
      intro u _
      by_cases hu : u = (s.procs p).viewNum
      · subst hu
        rw [hVLv]
        exact List.prefix_append _ _
      · rw [hVLu u hu]
        exact prefix_self _
    vl_change := by
      intro u hne
      by_cases hu : u = (s.procs p).viewNum
      · subst hu
        exact ⟨hl', Nat.le_refl _⟩
      · exact absurd (hVLu u hu) hne
    new_ok := by intro v n q hm; simp at hm
    new_sv := by intro v L k hm; simp at hm
    new_dvc := by intro v L lnv k q hm; simp at hm }
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  have hcl := hp.commit_le
  have hfacts : ProcFacts s' VL' p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lnv_le_view
    · exact hp.normal_iff
    · show (s.procs p).log ++ [cmd] <+: VL' (s.procs p).lastNormalView
      rw [hlnv, hVLv, hlog]
      exact prefix_self _
    · intro _
      show (s.procs p).log ++ [cmd] = VL' (s.procs p).lastNormalView
      rw [hlnv, hVLv, hlog]
    · exact ⟨L, hf.startLog hsl, hL.trans (List.prefix_append _ _)⟩
    · show (s.procs p).commitNum ≤ ((s.procs p).log ++ [cmd]).length
      simp only [List.length_append, List.length_singleton]
      omega
    · exact ⟨w, hw, hf.chosen hch⟩
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hpw
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hpw
      · simp at hsv
  refine ⟨VL', _, hf, inv_of_frame hf h hfacts ?_ ?_⟩
  · intro m hm
    rw [mem_single_msg hm]
    refine ⟨hf.started hstarted, by omega, ?_, ?_, by omega, w, by omega, hf.chosen hch⟩
    · rw [hVLv, ← hlog]
      simp
    · rw [hVLv, ← hlog]
      simp
  · intro v hs
    rcases hf.started_cases hs with hs | ⟨_, _, hsv⟩
    · by_cases hv : v = (s.procs p).viewNum
      · subst hv
        rw [hVLv]
        refine List.nodup_append.mpr ⟨h.started_nodup _ hs, by simp, ?_⟩
        intro a ha b hb hab
        simp only [List.mem_singleton] at hb
        subst hb hab
        exact hcmd (hlog ▸ ha)
      · rw [hVLu v hv]
        exact h.started_nodup v hs
    · simp at hsv

theorem step_sendCommit (h : Inv s VL) (hstep : sendCommit p s s') : StepInv s s' VL p := by
  obtain ⟨hn, _, hps, hms⟩ := hstep
  have hp := h.procFacts p
  refine step_unchanged (p := p) h hps hms (by simp) (by simp) (by simp) ?_
  intro hf
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  obtain ⟨L, hsl, _⟩ := hp.start_log
  have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := hp.normal_iff.mp hn
  exact ⟨hf.started (hlnv ▸ startLog_started hsl), w, Nat.le_trans hw hp.lnv_le_view,
    hf.chosen hch⟩

theorem step_commitOps (h : Inv s VL) (hstep : commitOps p s s') : StepInv s s' VL p := by
  obtain ⟨hn, hl, k, _, hkl, hcard, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hl' : primary c (s.procs p).viewNum = p := hl
  have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := hp.normal_iff.mp hn
  have hlog : (s.procs p).log = VL (s.procs p).viewNum := by
    rw [← hlnv]
    exact hp.leader_log (by rw [hlnv]; exact hl')
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hstarted : Started s (s.procs p).viewNum := hlnv ▸ startLog_started hsl
  have hms' : s'.msgs = s.msgs ++ [] := by rw [hms, List.append_nil]
  have hf : Frame s s' VL VL p [] :=
    frame_same hself hother hms'
      ⟨Nat.le_refl _, Nat.le_refl _, fun _ => prefix_self _, by show _ ≤ k; omega⟩
      (by simp) (by simp) (by simp)
  have hack : ackers s' (s.procs p).viewNum k p.val = ackers s (s.procs p).viewNum k p.val := by
    unfold ackers
    rw [hms]
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lnv_le_view
    · exact hp.normal_iff
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact hkl
    · refine ⟨(s.procs p).viewNum, Nat.le_of_eq hlnv.symm, Or.inr ⟨hf.started hstarted, ?_, ?_⟩⟩
      · show k ≤ (VL (s.procs p).viewNum).length
        rw [← hlog]
        exact hkl
      · rw [hl', hack]
        exact hcard
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hpw
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hpw
      · simp at hsv
  exact ⟨VL, _, hf, inv_of_frame hf h hfacts (by simp) (nodup_same hf h (by simp))⟩

theorem step_acceptPrepare (h : Inv s VL) (hstep : acceptPrepare p s s') : StepInv s s' VL p := by
  obtain ⟨hn, hnp, cmd, n, k, hmem, hn', hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hnp' : primary c (s.procs p).viewNum ≠ p := hnp
  have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := hp.normal_iff.mp hn
  obtain ⟨hsv, _, hl, hget, hlt, w, hw, hch⟩ := h.msg_inv _ hmem
  subst hn'
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  obtain ⟨w₀, hw₀, hch₀⟩ := hp.commit_chosen
  have hcl := hp.commit_le
  have hsv' : ∀ v (L : List Cmd) k, Msg.startView v L k ∉
      [Msg.prepareOk (s.procs p).viewNum ((s.procs p).log.length + 1) p.val] := by simp
  have hf : Frame s s' VL VL p
      [.prepareOk (s.procs p).viewNum ((s.procs p).log.length + 1) p.val] :=
    frame_same hself hother hms
      ⟨Nat.le_refl _, Nat.le_refl _, fun _ => List.prefix_append _ _, Nat.le_max_left _ _⟩
      (by
        intro v n q hm
        simp only [List.mem_singleton, Msg.prepareOk.injEq] at hm
        exact ⟨hm.2.2, Nat.le_of_eq hm.1.symm⟩) hsv' (by simp)
  have hnewlog : (s.procs p).log ++ [cmd] <+: VL (s.procs p).viewNum := by
    apply prefix_concat_of_getElem? (hlnv ▸ hp.log_prefix)
    rw [show (s.procs p).log.length = (s.procs p).log.length + 1 - 1 by omega]
    exact hget
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lnv_le_view
    · exact hp.normal_iff
    · show (s.procs p).log ++ [cmd] <+: VL (s.procs p).lastNormalView
      rw [hlnv]
      exact hnewlog
    · intro hpl
      exact absurd (hlnv ▸ hpl) hnp'
    · exact ⟨L, hf.startLog hsl, hL.trans (List.prefix_append _ _)⟩
    · show max (s.procs p).commitNum k ≤ ((s.procs p).log ++ [cmd]).length
      simp only [List.length_append, List.length_singleton]
      exact Nat.max_le.mpr ⟨by omega, by omega⟩
    · show ∃ w ≤ (s.procs p).lastNormalView, Chosen s' VL w (max (s.procs p).commitNum k)
      rcases Nat.le_total k (s.procs p).commitNum with hle | hle
      · rw [Nat.max_eq_left hle]
        exact ⟨w₀, hw₀, hf.chosen hch₀⟩
      · rw [Nat.max_eq_right hle]
        exact ⟨w, by omega, hf.chosen hch⟩
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hpw
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hpw
      · simp at hsv
  refine ⟨VL, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv')⟩
  intro m hm
  rw [mem_single_msg hm]
  refine ⟨p, rfl, hf.started hsv, by omega, ?_, ?_⟩
  · rw [hself]
    show (s.procs p).viewNum ≤ (s.procs p).lastNormalView
    omega
  · rw [hself]
    intro _
    show (s.procs p).log.length + 1 ≤ ((s.procs p).log ++ [cmd]).length
    simp

theorem step_acceptCommit (h : Inv s VL) (hstep : acceptCommit p s s') : StepInv s s' VL p := by
  obtain ⟨hn, _, k, hmem, hlt, hkl, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := hp.normal_iff.mp hn
  obtain ⟨_, w, hw, hch⟩ := h.msg_inv _ hmem
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hms' : s'.msgs = s.msgs ++ [] := by rw [hms, List.append_nil]
  have hf : Frame s s' VL VL p [] :=
    frame_same hself hother hms'
      ⟨Nat.le_refl _, Nat.le_refl _, fun _ => prefix_self _, by show _ ≤ k; omega⟩
      (by simp) (by simp) (by simp)
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lnv_le_view
    · exact hp.normal_iff
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact hkl
    · exact ⟨w, by show w ≤ (s.procs p).lastNormalView; omega, hf.chosen hch⟩
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hpw
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hpw
      · simp at hsv
  exact ⟨VL, _, hf, inv_of_frame hf h hfacts (by simp) (nodup_same hf h (by simp))⟩

/-! ## View change -/

/--
`p` moves to a later view `w` with status `view-change`, keeping its log and
last normal view, and sends a START-VIEW-CHANGE or GET-STATE for `w`. This is
§6.1 and, with the refinement, the first half of §7 case 2.
-/
theorem step_moveView (h : Inv s VL) {w : Nat} {x : Msg Cmd}
    (hlt : (s.procs p).viewNum < w)
    (hself : s'.procs p =
      { s.procs p with viewNum := w, status := .viewChange, dvcSent := false })
    (hother : ∀ q, q ≠ p → s'.procs q = s.procs q) (hms : s'.msgs = s.msgs ++ [x])
    (hx : x = .startViewChange w p.val ∨ ∃ n', x = .getState w n' p.val) : StepInv s s' VL p := by
  have hp := h.procFacts p
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  obtain ⟨w₀, hw₀, hch₀⟩ := hp.commit_chosen
  have hlv := hp.lnv_le_view
  have hsv : ∀ v (L : List Cmd) k, Msg.startView v L k ∉ [x] := by
    intro v L k hm
    rcases hx with rfl | ⟨_, rfl⟩ <;> simp at hm
  have hf : Frame s s' VL VL p [x] :=
    frame_same hself hother hms
      ⟨Nat.le_of_lt hlt, Nat.le_refl _, fun _ => prefix_self _, Nat.le_refl _⟩
      (by
        intro v n q hm
        rcases hx with rfl | ⟨_, rfl⟩ <;> simp at hm) hsv
      (by
        intro v L lnv k q hm
        rcases hx with rfl | ⟨_, rfl⟩ <;> simp at hm)
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · show Status.viewChange ≠ .recovering
      simp
    · show (s.procs p).lastNormalView ≤ w
      omega
    · show Status.viewChange = .normal ↔ (s.procs p).lastNormalView = w
      constructor
      · intro e
        cases e
      · intro e
        omega
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact hp.commit_le
    · exact ⟨w₀, hw₀, hf.chosen hch₀⟩
    · show Status.viewChange = .viewChange → false = false →
        ∀ L' lnv' k', Msg.doViewChange w L' lnv' k' p.val ∉ s'.msgs
      intro _ _ L' lnv' k' hd
      rcases hf.mem_cases hd with hd | hd
      · obtain ⟨p', hp', _, hview, _⟩ := h.msg_inv _ hd
        have hpp : p' = p := Fin.ext hp'
        subst hpp
        omega
      · rcases hx with rfl | ⟨_, rfl⟩ <;> simp at hd
    · intro _ e
      cases e
    · intro w' hs' hpw
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · exact hp.leader_started w' hs' hpw
      · exact absurd hsv' (hsv _ _ _)
  refine ⟨VL, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv)⟩
  intro m hm
  rw [mem_single_msg hm]
  rcases hx with rfl | ⟨_, rfl⟩ <;> trivial

theorem step_startViewChange (h : Inv s VL) {w : Nat} (hstep : startViewChange p s s' w) :
    StepInv s s' VL p := by
  obtain ⟨_, hlt, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hif : (if (s.procs p).status = .normal then (s.procs p).viewNum
      else (s.procs p).lastNormalView) = (s.procs p).lastNormalView := by
    split
    · rename_i hn
      exact ((h.normal_iff p).mp hn).symm
    · rfl
  exact step_moveView h hlt (by rw [hself, hif]) hother hms (Or.inl rfl)

theorem step_sendDoViewChange (h : Inv s VL) (hstep : sendDoViewChange p s s') :
    StepInv s s' VL p := by
  obtain ⟨hst, hds, _, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  have hlv := hp.lnv_le_view
  have hne : (s.procs p).lastNormalView ≠ (s.procs p).viewNum := by
    intro e
    have := hp.normal_iff.mpr e
    rw [hst] at this
    cases this
  have hno := hp.no_dvc hst hds
  have hsv : ∀ v (L' : List Cmd) k, Msg.startView v L' k ∉ [Msg.doViewChange (s.procs p).viewNum
      (s.procs p).log (s.procs p).lastNormalView (s.procs p).commitNum p.val] := by simp
  have hf : Frame s s' VL VL p [.doViewChange (s.procs p).viewNum
      (s.procs p).log (s.procs p).lastNormalView (s.procs p).commitNum p.val] := {
    msgs := hms
    other := hother
    progress := by
      rw [hself]
      exact ⟨Nat.le_refl _, Nat.le_refl _, fun _ => prefix_self _, Nat.le_refl _⟩
    vl_grow := fun _ _ => prefix_self _
    vl_change := fun _ h => (h rfl).elim
    new_ok := by intro v n q hm; simp at hm
    new_sv := fun v L k hm => absurd hm (hsv v L k)
    new_dvc := by
      intro v L' lnv k q hm
      simp only [List.mem_singleton, Msg.doViewChange.injEq] at hm
      obtain ⟨rfl, rfl, rfl, rfl, rfl⟩ := hm
      refine ⟨rfl, hno, ?_⟩
      intro L'' lnv' k' hm'
      simp only [List.mem_singleton, Msg.doViewChange.injEq] at hm'
      exact ⟨hm'.2.1, hm'.2.2.1, hm'.2.2.2.1⟩ }
  have hnewmem : Msg.doViewChange (s.procs p).viewNum (s.procs p).log
      (s.procs p).lastNormalView (s.procs p).commitNum p.val ∈ s'.msgs :=
    hf.mem_new (List.mem_singleton_self _)
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lnv_le_view
    · exact hp.normal_iff
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact hp.commit_le
    · exact ⟨w, hw, hf.chosen hch⟩
    · intro _ e
      cases e
    · intro _ _
      exact ⟨_, Nat.le_refl _, hnewmem⟩
    · intro w' hs' hpw
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · exact hp.leader_started w' hs' hpw
      · simp at hsv'
  refine ⟨VL, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv)⟩
  intro m hm
  rw [mem_single_msg hm]
  refine ⟨p, rfl, by omega, ?_, hp.log_prefix, hp.leader_log, ⟨L, hf.startLog hsl, hL⟩,
    hp.commit_le, ⟨w, hw, hf.chosen hch⟩, ?_, ?_, ?_⟩
  · rw [hself]
    exact Nat.le_refl _
  · intro w' n hok _
    rcases hf.mem_cases hok with hok | hok
    · obtain ⟨p', hp', _, _, hwl, hlog⟩ := h.msg_inv _ hok
      have hpp : p' = p := Fin.ext hp'
      subst hpp
      exact ⟨hwl, fun e => hlog e.symm⟩
    · simp at hok
  · intro w' hs' hpw _
    rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
    · exact hp.leader_started w' hs' hpw
    · simp at hsv'
  · intro L' lnv' k' hd
    rcases hf.mem_cases hd with hd | hd
    · exact absurd hd (hno _ _ _)
    · simp only [List.mem_singleton, Msg.doViewChange.injEq] at hd
      exact ⟨hd.2.1, hd.2.2.1, hd.2.2.2.1⟩

/--
The commit-number a new primary starts its view with, the largest in its
DO-VIEW-CHANGE quorum, is chosen in an earlier view and within the log it
starts from.
-/
theorem startView_commit (h : Inv s VL) {w : Nat} {Q : List (Msg Cmd)} (hQ : DvcQuorum s w Q)
    {L : List Cmd} {lnv k j : Nat} (hd : Msg.doViewChange w L lnv k j ∈ Q)
    (hmax : ∀ L₂ lnv₂ k₂ j₂, Msg.doViewChange w L₂ lnv₂ k₂ j₂ ∈ Q →
      lnv₂ < lnv ∨ (lnv₂ = lnv ∧ L₂.length ≤ L.length)) :
    (∃ w' < w, Chosen s VL w' ((Q.map dvcCommit).foldl max 0)) ∧
      (Q.map dvcCommit).foldl max 0 ≤ L.length := by
  have hw0 : 0 < w := by
    obtain ⟨_, _, hlt, _⟩ := h.msg_inv _ (hQ.mem _ hd).1
    omega
  rcases foldl_max_cases (Q.map dvcCommit) 0 with hK | hK
  · rw [hK]
    exact ⟨⟨0, hw0, Or.inl rfl⟩, Nat.zero_le _⟩
  · obtain ⟨m, hm, hmK⟩ := List.mem_map.mp hK
    obtain ⟨L₂, lnv₂, k₂, j₂, rfl⟩ := of_isDoViewChangeFor (hQ.mem m hm).2
    simp only [dvcCommit] at hmK
    rw [← hmK]
    obtain ⟨_, _, hlt₂, _, _, _, _, _, ⟨w₂, hw₂, hch₂⟩, _⟩ := h.msg_inv _ (hQ.mem _ hm).1
    refine ⟨⟨w₂, by omega, hch₂⟩, ?_⟩
    have hpre := quorum_prefix h (fun u _ => chosen_prefix h u) hQ hd hmax hch₂ (by omega)
    have := hpre.length_le
    rwa [chosen_take_length hch₂] at this

theorem step_startView (h : Inv s VL) (hstep : startView p s s') : StepInv s s' VL p := by
  obtain ⟨hst, hpw, Q, hQm, hQnd, hQs, hpQ, L, lnvd, kd, jd, hd, hmax, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hQ : DvcQuorum s (s.procs p).viewNum Q := ⟨hQm, hQnd, hQs⟩
  have hlv := hp.lnv_le_view
  have hlt : (s.procs p).lastNormalView < (s.procs p).viewNum := by
    have : (s.procs p).lastNormalView ≠ (s.procs p).viewNum := by
      intro e
      have := hp.normal_iff.mpr e
      rw [hst] at this
      cases this
    omega
  have hns : ¬ Started s (s.procs p).viewNum := by
    intro hs
    have := hp.leader_started _ hs hpw
    omega
  obtain ⟨⟨wK, hwK, hchK⟩, hKL⟩ := startView_commit h hQ hd hmax
  obtain ⟨_, _, _, _, hLpre, _, ⟨L₀, hsl₀, _⟩, _⟩ := h.msg_inv _ (hQm _ hd).1
  -- The new primary's own DO-VIEW-CHANGE is in the quorum, so its commit-number does not drop.
  have hcommit : (s.procs p).commitNum ≤ (Q.map dvcCommit).foldl max 0 := by
    obtain ⟨m, hm, hmp⟩ := List.mem_map.mp hpQ
    obtain ⟨L₂, lnv₂, k₂, j₂, rfl⟩ := of_isDoViewChangeFor (hQm m hm).2
    simp only [dvcSender] at hmp
    subst hmp
    have hm' := (hQm _ hm).1
    cases hds : (s.procs p).dvcSent
    · exact absurd hm' (hp.no_dvc hst hds _ _ _)
    · obtain ⟨_, _, _, _, _, _, _, _, _, _, _, huniq⟩ := h.msg_inv _ hm'
      obtain ⟨k, hkc, hown⟩ := hp.own_dvc hst hds
      obtain ⟨_, _, hk⟩ := huniq _ _ _ hown
      rw [hk] at hkc
      exact Nat.le_trans hkc
        (le_foldl_max (List.mem_map.mpr ⟨_, hm, (rfl : dvcCommit _ = k₂)⟩) 0)
  obtain ⟨VL', hVLv, hVLu⟩ : ∃ VL' : Nat → List Cmd,
      VL' (s.procs p).viewNum = L ∧ ∀ u, u ≠ (s.procs p).viewNum → VL' u = VL u :=
    ⟨update VL (s.procs p).viewNum L, by simp [update], fun u hu => by simp [update, hu]⟩
  have hf : Frame s s' VL VL' p
      [.startView (s.procs p).viewNum L ((Q.map dvcCommit).foldl max 0)] := {
    msgs := hms
    other := hother
    progress := by
      rw [hself]
      exact ⟨Nat.le_refl _, by show _ ≤ (s.procs p).viewNum; omega,
        fun e => absurd e (by show ¬ (s.procs p).viewNum = _; omega), hcommit⟩
    vl_grow := by
      intro u hs
      have hu : u ≠ (s.procs p).viewNum := fun e => hns (e ▸ hs)
      rw [hVLu u hu]
      exact prefix_self _
    vl_change := by
      intro u hne
      by_cases hu : u = (s.procs p).viewNum
      · subst hu
        exact ⟨hpw, Nat.le_refl _⟩
      · exact absurd (hVLu u hu) hne
    new_ok := by intro v n q hm; simp at hm
    new_sv := by
      intro v L' k' hm
      simp only [List.mem_singleton, Msg.startView.injEq] at hm
      obtain ⟨rfl, rfl, rfl⟩ := hm
      refine ⟨hpw, Nat.le_refl _, hns, ?_⟩
      intro L'' k'' hm'
      simp only [List.mem_singleton, Msg.startView.injEq] at hm'
      exact hm'.2
    new_dvc := by intro v L lnv k q hm; simp at hm }
  have hsvmem : Msg.startView (s.procs p).viewNum L ((Q.map dvcCommit).foldl max 0) ∈ s'.msgs :=
    hf.mem_new (List.mem_singleton_self _)
  have hfacts : ProcFacts s' VL' p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · show Status.normal ≠ .recovering
      simp
    · exact Nat.le_refl (s.procs p).viewNum
    · show Status.normal = .normal ↔ (s.procs p).viewNum = (s.procs p).viewNum
      simp
    · show L <+: VL' (s.procs p).viewNum
      rw [hVLv]
      exact prefix_self _
    · intro _
      show L = VL' (s.procs p).viewNum
      rw [hVLv]
    · exact ⟨L, Or.inr ⟨_, hsvmem⟩, prefix_self _⟩
    · exact hKL
    · exact ⟨wK, by show wK ≤ (s.procs p).viewNum; omega, hf.chosen hchK⟩
    · intro e
      cases e
    · intro e
      cases e
    · intro w' hs' hpw'
      show w' ≤ (s.procs p).viewNum
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · have := hp.leader_started w' hs' hpw'
        omega
      · simp only [List.mem_singleton, Msg.startView.injEq] at hsv'
        omega
  refine ⟨VL', _, hf, inv_of_frame hf h hfacts ?_ ?_⟩
  · intro m hm
    rw [mem_single_msg hm]
    refine ⟨by omega, by rw [hVLv]; exact prefix_self _, ?_, hKL,
      ⟨wK, by omega, hf.chosen hchK⟩, Q, ?_, hQnd, hQs, lnvd, kd, jd, hd, hmax⟩
    · intro L' k' hsv
      rcases hf.mem_cases hsv with hsv | hsv
      · exact absurd (Or.inr ⟨L', k', hsv⟩) hns
      · simp only [List.mem_singleton, Msg.startView.injEq] at hsv
        exact hsv.2
    · intro m hm
      exact ⟨hf.mem (hQm m hm).1, (hQm m hm).2⟩
  · intro u hs
    rcases hf.started_cases hs with hs | ⟨_, _, hsv'⟩
    · have hu : u ≠ (s.procs p).viewNum := fun e => hns (e ▸ hs)
      rw [hVLu u hu]
      exact h.started_nodup u hs
    · simp only [List.mem_singleton, Msg.startView.injEq] at hsv'
      obtain ⟨rfl, _⟩ := hsv'
      rw [hVLv]
      exact hLpre.sublist.nodup (h.started_nodup _ (startLog_started hsl₀))

theorem step_acceptStartView (h : Inv s VL) (hstep : acceptStartView p s s') :
    StepInv s s' VL p := by
  obtain ⟨_, w, L, k, hmem, hpw, hcond, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  obtain ⟨new, hms, hnewmem⟩ : ∃ new, s'.msgs = s.msgs ++ new ∧
      ∀ m ∈ new, m = Msg.prepareOk w L.length p.val :=
    ⟨_, hms, by intro m hm; split at hm <;> simp_all⟩
  have hp := h.procFacts p
  have hlv := hp.lnv_le_view
  have hlt : (s.procs p).lastNormalView < w ∧ (s.procs p).viewNum ≤ w := by
    rcases hcond with hgt | ⟨rfl, hvc⟩
    · exact ⟨by omega, by omega⟩
    · refine ⟨?_, Nat.le_refl _⟩
      have : (s.procs p).lastNormalView ≠ (s.procs p).viewNum := by
        intro e
        have := hp.normal_iff.mpr e
        rw [hvc] at this
        cases this
      omega
  obtain ⟨hlt, hvle⟩ := hlt
  have hstarted : Started s w := Or.inr ⟨L, k, hmem⟩
  have hsl : StartLog s w L := Or.inr ⟨k, hmem⟩
  obtain ⟨_, hLw, _, hkL, ⟨w₁, hw₁, hch₁⟩, _⟩ := h.msg_inv _ hmem
  obtain ⟨w₀, hw₀, hch₀⟩ := hp.commit_chosen
  have hcommit : (s.procs p).commitNum ≤ L.length := by
    have hpre := chosen_prefix h w w₀ _ L hch₀ (by omega) hsl
    have := hpre.length_le
    rwa [chosen_take_length hch₀] at this
  have hsv : ∀ v (L' : List Cmd) k', Msg.startView v L' k' ∉ new := by
    intro v L' k' hm
    cases hnewmem _ hm
  have hf : Frame s s' VL VL p new :=
    frame_same hself hother hms
      ⟨hvle, by show _ ≤ w; omega, fun e => absurd e (by show ¬ w = _; omega),
        Nat.le_max_left _ _⟩
      (by
        intro v n q hm
        have he := hnewmem _ hm
        simp only [Msg.prepareOk.injEq] at he
        exact ⟨he.2.2, he.1 ▸ hvle⟩) hsv
      (by
        intro v L' lnv' k' q hm
        cases hnewmem _ hm)
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · show Status.normal ≠ .recovering
      simp
    · exact Nat.le_refl w
    · show Status.normal = .normal ↔ w = w
      simp
    · exact hLw
    · intro hpl
      exact absurd hpl hpw
    · exact ⟨L, hf.startLog hsl, prefix_self _⟩
    · exact Nat.max_le.mpr ⟨hcommit, hkL⟩
    · show ∃ w' ≤ w, Chosen s' VL w' (max (s.procs p).commitNum k)
      rcases Nat.le_total k (s.procs p).commitNum with hle | hle
      · rw [Nat.max_eq_left hle]
        exact ⟨w₀, by omega, hf.chosen hch₀⟩
      · rw [Nat.max_eq_right hle]
        exact ⟨w₁, hw₁, hf.chosen hch₁⟩
    · intro e
      cases e
    · intro e
      cases e
    · intro w' hs' hpw'
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · have := hp.leader_started w' hs' hpw'
        show w' ≤ w
        omega
      · exact absurd hsv' (hsv _ _ _)
  refine ⟨VL, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv)⟩
  intro m hm
  rw [hnewmem m hm]
  refine ⟨p, rfl, hf.started hstarted, hLw.length_le, ?_, ?_⟩
  · rw [hself]
    exact Nat.le_refl w
  · rw [hself]
    intro _
    exact Nat.le_refl _

/-! ## State transfer -/

theorem step_laterView (h : Inv s VL) (hstep : laterView p s s') : StepInv s s' VL p := by
  obtain ⟨hn, _, w, _, _, hlt, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := (h.normal_iff p).mp hn
  exact step_moveView h hlt (by rw [hself, ← hlnv]) hother hms (Or.inr ⟨_, rfl⟩)

theorem step_requestState (h : Inv s VL) (hstep : requestState p s s') : StepInv s s' VL p := by
  obtain ⟨_, hps, hms⟩ := hstep
  exact step_unchanged (p := p) h hps hms (by simp) (by simp) (by simp) (fun _ => trivial)

theorem step_answerGetState (h : Inv s VL) (hstep : answerGetState p s s') : StepInv s s' VL p := by
  obtain ⟨hn, n', i, _, _, hn'l, hps, hms⟩ := hstep
  have hp := h.procFacts p
  have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := hp.normal_iff.mp hn
  refine step_unchanged (p := p) h hps hms (by simp) (by simp) (by simp) ?_
  intro hf
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  have hlen : (s.procs p).log.length - ((s.procs p).log.drop n').length = n' := by
    rw [List.length_drop]
    omega
  refine ⟨hf.started (hlnv ▸ startLog_started hsl), (s.procs p).log,
    hlnv ▸ hp.log_prefix, rfl, by simp, by rw [hlen], ⟨L, hf.startLog (hlnv ▸ hsl), hL⟩,
    hp.commit_le, w, by omega, hf.chosen hch⟩

theorem step_acceptNewState (h : Inv s VL) (hstep : acceptNewState p s s') :
    StepInv s s' VL p := by
  obtain ⟨l, n, k, hmem, _, hcase, hms⟩ := hstep
  have hp := h.procFacts p
  have hlv := hp.lnv_le_view
  obtain ⟨hs, R, hR, hRn, _, hl, ⟨L₀, hsl₀, hL₀⟩, hk, w₁, hw₁, hch₁⟩ := h.msg_inv _ hmem
  obtain ⟨w₀, hw₀, hch₀⟩ := hp.commit_chosen
  have hcl := hp.commit_le
  have hok : ∀ v n' q, (Msg.prepareOk v n' q : Msg Cmd) ∈ [Msg.prepareOk (s.procs p).viewNum n p.val] →
      q = p.val ∧ (s.procs p).viewNum ≤ v := by
    intro v n' q hm
    simp only [List.mem_singleton, Msg.prepareOk.injEq] at hm
    exact ⟨hm.2.2, Nat.le_of_eq hm.1.symm⟩
  rcases hcase with ⟨hn, hlen, hps⟩ | ⟨hvc, hlen, hps⟩
  · -- Case 1: a normal replica appends what follows its op-number.
    obtain ⟨hself, hother⟩ := procs_of_update hps
    have hlnv : (s.procs p).lastNormalView = (s.procs p).viewNum := hp.normal_iff.mp hn
    have hlogR : (s.procs p).log <+: R :=
      List.prefix_of_prefix_length_le (hlnv ▸ hp.log_prefix) hR (by omega)
    rw [hlen] at hl
    have hnewlog : (s.procs p).log ++ l = R := by
      obtain ⟨t, rfl⟩ := hlogR
      rw [hl, List.drop_left]
    obtain ⟨L, hsl, hL⟩ := hp.start_log
    have hf : Frame s s' VL VL p [.prepareOk (s.procs p).viewNum n p.val] :=
      frame_same hself hother hms
        ⟨Nat.le_refl _, Nat.le_refl _, fun _ => List.prefix_append _ _, Nat.le_max_left _ _⟩
        hok (by simp) (by simp)
    have hfacts : ProcFacts s' VL p := by
      refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
      · exact hp.not_recovering
      · exact hp.lnv_le_view
      · exact hp.normal_iff
      · show (s.procs p).log ++ l <+: VL (s.procs p).lastNormalView
        rw [hnewlog, hlnv]
        exact hR
      · intro hpl
        show (s.procs p).log ++ l = VL (s.procs p).lastNormalView
        have hlog := hp.leader_log hpl
        rw [hnewlog]
        rw [hlnv] at hlog ⊢
        apply hR.eq_of_length
        have := hR.length_le
        have := hlogR.length_le
        rw [hlog] at this
        omega
      · exact ⟨L, hf.startLog hsl, hL.trans (List.prefix_append _ _)⟩
      · show max (s.procs p).commitNum k ≤ ((s.procs p).log ++ l).length
        rw [hnewlog]
        have := hlogR.length_le
        exact Nat.max_le.mpr ⟨by omega, by omega⟩
      · show ∃ w ≤ (s.procs p).lastNormalView, Chosen s' VL w (max (s.procs p).commitNum k)
        rcases Nat.le_total k (s.procs p).commitNum with hle | hle
        · rw [Nat.max_eq_left hle]
          exact ⟨w₀, hw₀, hf.chosen hch₀⟩
        · rw [Nat.max_eq_right hle]
          exact ⟨w₁, by omega, hf.chosen hch₁⟩
      · intro hst
        exact absurd (hn.symm.trans hst) (by simp)
      · intro hst
        exact absurd (hn.symm.trans hst) (by simp)
      · intro w' hs' hpw
        rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
        · exact hp.leader_started w' hs' hpw
        · simp at hsv
    refine ⟨VL, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h (by simp))⟩
    intro m hm
    rw [mem_single_msg hm]
    refine ⟨p, rfl, hf.started hs, hRn ▸ hR.length_le, ?_, ?_⟩
    · rw [hself]
      show (s.procs p).viewNum ≤ (s.procs p).lastNormalView
      omega
    · rw [hself]
      intro _
      show n ≤ ((s.procs p).log ++ l).length
      simp [hnewlog, hRn]
  · -- Case 2: a replica waiting after a later view replaces what follows its commit-number.
    obtain ⟨hself, hother⟩ := procs_of_update hps
    have hlt : (s.procs p).lastNormalView < (s.procs p).viewNum := by
      have : (s.procs p).lastNormalView ≠ (s.procs p).viewNum := by
        intro e
        have := hp.normal_iff.mpr e
        rw [hvc] at this
        cases this
      omega
    obtain ⟨wc, hwc, hchc, hcom⟩ := committed_eq_chosen h p
    have hcR : (s.procs p).log.take (s.procs p).commitNum <+: R := by
      have hpre := chosen_prefix h _ wc _ L₀ hchc (by omega) hsl₀
      have : committed (s.procs p) = (s.procs p).log.take (s.procs p).commitNum := rfl
      rw [← this, hcom]
      exact hpre.trans hL₀
    have hclen : ((s.procs p).log.take (s.procs p).commitNum).length = (s.procs p).commitNum := by
      simp [List.length_take, Nat.min_eq_left hcl]
    rw [hlen] at hl
    have hnewlog : (s.procs p).log.take (s.procs p).commitNum ++ l = R := by
      obtain ⟨t, ht⟩ := hcR
      rw [hl, ← ht, List.drop_left' hclen]
    have hf : Frame s s' VL VL p [.prepareOk (s.procs p).viewNum n p.val] :=
      frame_same hself hother hms
        ⟨Nat.le_refl _, by show _ ≤ (s.procs p).viewNum; omega,
          fun e => absurd e (by show ¬ (s.procs p).viewNum = _; omega), Nat.le_max_left _ _⟩
        hok (by simp) (by simp)
    have hfacts : ProcFacts s' VL p := by
      refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
      · show Status.normal ≠ .recovering
        simp
      · exact Nat.le_refl (s.procs p).viewNum
      · show Status.normal = .normal ↔ (s.procs p).viewNum = (s.procs p).viewNum
        simp
      · show (s.procs p).log.take (s.procs p).commitNum ++ l <+: VL (s.procs p).viewNum
        rw [hnewlog]
        exact hR
      · intro hpl
        have := hp.leader_started _ hs hpl
        omega
      · show ∃ L, StartLog s' (s.procs p).viewNum L ∧
          L <+: (s.procs p).log.take (s.procs p).commitNum ++ l
        rw [hnewlog]
        exact ⟨L₀, hf.startLog hsl₀, hL₀⟩
      · show max (s.procs p).commitNum k ≤
          ((s.procs p).log.take (s.procs p).commitNum ++ l).length
        rw [hnewlog]
        exact Nat.max_le.mpr ⟨by omega, by omega⟩
      · show ∃ w ≤ (s.procs p).viewNum, Chosen s' VL w (max (s.procs p).commitNum k)
        rcases Nat.le_total k (s.procs p).commitNum with hle | hle
        · rw [Nat.max_eq_left hle]
          exact ⟨w₀, by omega, hf.chosen hch₀⟩
        · rw [Nat.max_eq_right hle]
          exact ⟨w₁, hw₁, hf.chosen hch₁⟩
      · intro e
        cases e
      · intro e
        cases e
      · intro w' hs' hpw
        show w' ≤ (s.procs p).viewNum
        rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
        · have := hp.leader_started w' hs' hpw
          omega
        · simp at hsv
    refine ⟨VL, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h (by simp))⟩
    intro m hm
    rw [mem_single_msg hm]
    refine ⟨p, rfl, hf.started hs, hRn ▸ hR.length_le, ?_, ?_⟩
    · rw [hself]
      exact Nat.le_refl (s.procs p).viewNum
    · rw [hself]
      intro _
      show n ≤ ((s.procs p).log.take (s.procs p).commitNum ++ l).length
      simp [hnewlog, hRn]

end steps

/-! ## The invariant is inductive -/

theorem inv_step {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Replica c}
    (h : Inv s VL) (hstep : Step p s s') : StepInv s s' VL p := by
  rcases hstep with hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs
  · exact step_clientRequest h hs
  · exact step_sendCommit h hs
  · exact step_commitOps h hs
  · exact step_acceptPrepare h hs
  · exact step_acceptCommit h hs
  · exact step_startViewChange h hs.2
  · obtain ⟨w, _, hs⟩ := hs
    exact step_startViewChange h hs
  · exact step_sendDoViewChange h hs
  · exact step_startView h hs
  · exact step_acceptStartView h hs
  · exact step_laterView h hs
  · exact step_requestState h hs
  · exact step_answerGetState h hs
  · exact step_acceptNewState h hs

/-- A chosen prefix stays chosen when cut shorter. -/
theorem chosen_le {s : Sys c Cmd} {VL : Nat → List Cmd} {w k k' : Nat}
    (hch : Chosen s VL w k) (hk : k' ≤ k) : Chosen s VL w k' := by
  rcases hch with rfl | ⟨hs, hkl, hacks⟩
  · exact Or.inl (Nat.le_zero.mp hk)
  · rcases Nat.eq_zero_or_pos k' with h0 | _
    · exact Or.inl h0
    · refine Or.inr ⟨hs, Nat.le_trans hk hkl, Nat.le_trans hacks (VsrTla.card_mono ?_)⟩
      intro x hx
      obtain ⟨n, hm, hkn, hne⟩ := mem_ackers.mp hx
      exact mem_ackers.mpr ⟨n, hm, Nat.le_trans hk hkn, hne⟩

/-- §8 (correction): a restart from disk changes nothing, so it keeps the invariant. -/
theorem inv_restart {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Replica c}
    (h : Inv s VL) (hstep : restart p s s') : Inv s' VL := by
  obtain ⟨_, hps, hms⟩ := hstep
  have : s' = s := by
    cases s
    cases s'
    simp only at hps hms
    subst hps hms
    rfl
  subst this
  exact h

theorem inv_init {s : Sys c Cmd} (h : Init s) : Inv s (fun _ => []) := by
  obtain ⟨hm, hp⟩ := h
  have hprocs : ∀ p, s.procs p = initProc := fun p => congrFun hp p
  have hmsgs : ∀ m, m ∉ s.msgs := by
    intro m hmem
    rw [hm] at hmem
    cases hmem
  have hstarted : ∀ v, Started s v → v = 0 := by
    intro v hs
    rcases hs with hs | ⟨L, k, hmem⟩
    · exact hs
    · exact absurd hmem (hmsgs _)
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; exact prefix_self _
  · intro p _; rw [hprocs]; rfl
  · intro p; rw [hprocs]; exact ⟨[], Or.inl ⟨rfl, rfl⟩, prefix_self _⟩
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; exact ⟨0, Nat.le_refl _, Or.inl rfl⟩
  · intro p; rw [hprocs]; intro hst; simp [initProc] at hst
  · intro p; rw [hprocs]; intro hst; simp [initProc] at hst
  · intro p w hs _; rw [hprocs, hstarted w hs]; exact Nat.le_refl _
  · intro v _; exact List.nodup_nil
  · intro m hmem; exact absurd hmem (hmsgs _)

end Vrr
