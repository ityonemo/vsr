/-
Each action of `VRNext` preserves the invariant, in behaviours without
failures (`maxFailures = 0`): the step establishes it for the process that
acts and for the messages it sends, and `inv_of_frame` does the rest.
-/

import VsrTla.Proofs.Frame
import VsrTla.Proofs.Bounds

set_option linter.unusedSectionVars false

namespace VsrTla

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Helpers -/

theorem prefix_self {α : Type} (l : List α) : l <+: l := ⟨[], List.append_nil _⟩

theorem prefix_concat_of_getElem? {α : Type} {A B : List α} {x : α} (h : A <+: B)
    (hx : B[A.length]? = some x) : A ++ [x] <+: B := by
  obtain ⟨t, rfl⟩ := h
  cases t with
  | nil => simp at hx
  | cons y t =>
    simp at hx
    subst hx
    exact ⟨t, by simp⟩

theorem procs_of_update {s s' : Sys c Cmd} {p : Fin c.numProcesses} {ps' : ProcState Cmd}
    (hps : s'.procs = update s.procs p ps') :
    s'.procs p = ps' ∧ ∀ q, q ≠ p → s'.procs q = s.procs q :=
  ⟨by rw [hps]; simp [update], fun q hq => by rw [hps]; simp [update, hq]⟩

theorem mem_single_msg {m x : Msg Cmd} (h : m ∈ [x]) : m = x := List.mem_singleton.mp h

/-- A frame for a step that leaves the view logs alone and starts no view. -/
theorem frame_same {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Fin c.numProcesses}
    {new : List (Msg Cmd)} {ps' : ProcState Cmd}
    (hself : s'.procs p = ps') (hother : ∀ q, q ≠ p → s'.procs q = s.procs q)
    (hms : s'.msgs = s.msgs ++ new) (hprog : Progress (s.procs p) ps')
    (hok : ∀ q w k, Msg.prepareOk q w k ∈ new → q = p.val ∧ (s.procs p).viewNum ≤ w)
    (hsv : ∀ L v cn, Msg.startView L v cn ∉ new)
    (hdvc : ∀ q v L cn lav, Msg.doViewChange q v L cn lav ∉ new) :
    Frame s s' VL VL p new where
  msgs := hms
  other := hother
  progress := by rw [hself]; exact hprog
  vl_grow := fun _ _ => prefix_self _
  vl_change := fun _ h => absurd rfl h
  new_ok := hok
  new_sv := fun L v cn h => absurd h (hsv L v cn)
  new_dvc := fun q v L cn lav h => absurd h (hdvc q v L cn lav)

/-- The invariant holds after a step, with view logs `VL'` related to the old ones by a frame. -/
def StepInv (s s' : Sys c Cmd) (VL : Nat → List Cmd) : Prop :=
  ∃ VL' p new, Frame s s' VL VL' p new ∧ Inv s' VL'

/-- When the view logs stay and no view starts, duplicate-free view logs carry over. -/
theorem nodup_same {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Fin c.numProcesses}
    {new : List (Msg Cmd)} (hf : Frame s s' VL VL p new) (h : Inv s VL)
    (hsv : ∀ L v cn, Msg.startView L v cn ∉ new) : ∀ v, Started s' v → (VL v).Nodup := by
  intro v hs
  rcases hf.started_cases hs with hs | ⟨L, cn, hm⟩
  · exact h.started_nodup v hs
  · exact absurd hm (hsv L v cn)

section steps

variable {s s' : Sys c Cmd} {VL : Nat → List Cmd} {p : Fin c.numProcesses}

/-! ## Normal operation -/

theorem step_sendPrepares (h : Inv s VL) (hn : (s.procs p).status = .normal)
    (hl : isLeader s p) (hstep : sendPrepares p s s') : StepInv s s' VL := by
  obtain ⟨cmd, hcmd, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hl' : (s.procs p).viewNum % c.numProcesses = p.val := hl
  have hlav : (s.procs p).lastActiveViewNum = (s.procs p).viewNum := hp.normal_iff.mp hn
  have hlog : (s.procs p).log = VL (s.procs p).viewNum := by
    rw [← hlav]
    exact hp.leader_log (by rw [hlav]; exact hl')
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hstarted : Started s (s.procs p).viewNum := hlav ▸ startLog_started hsl
  obtain ⟨VL', hVLv, hVLu⟩ : ∃ VL' : Nat → List Cmd,
      VL' (s.procs p).viewNum = VL (s.procs p).viewNum ++ [cmd] ∧
        ∀ u, u ≠ (s.procs p).viewNum → VL' u = VL u :=
    ⟨update VL (s.procs p).viewNum (VL (s.procs p).viewNum ++ [cmd]), by simp [update],
      fun u hu => by simp [update, hu]⟩
  have hf : Frame s s' VL VL' p
      [.prepare cmd (s.procs p).viewNum (s.procs p).commitNum ((s.procs p).log.length + 1)] := {
    msgs := hms
    other := hother
    progress := by
      rw [hself]
      exact ⟨Nat.le_refl _, Nat.le_refl _, fun _ => List.prefix_append _ _⟩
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
    new_ok := by intro q w k hm; simp at hm
    new_sv := by intro L v cn hm; simp at hm
    new_dvc := by intro q v L cn lav hm; simp at hm }
  have hfacts : ProcFacts s' VL' p := by
    obtain ⟨w, hw, hch⟩ := hp.commit_chosen
    have hcl := hp.commit_le
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lav_le_view
    · exact hp.normal_iff
    · show (s.procs p).log ++ [cmd] <+: VL' (s.procs p).lastActiveViewNum
      rw [hlav, hVLv, hlog]
      exact prefix_self _
    · intro _
      show (s.procs p).log ++ [cmd] = VL' (s.procs p).lastActiveViewNum
      rw [hlav, hVLv, hlog]
    · exact ⟨L, hf.startLog hsl, hL.trans (List.prefix_append _ _)⟩
    · show (s.procs p).commitNum ≤ ((s.procs p).log ++ [cmd]).length
      simp only [List.length_append, List.length_singleton]
      omega
    · exact ⟨w, hw, hf.chosen hch⟩
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hmod
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hmod
      · simp at hsv
  refine ⟨VL', p, _, hf, inv_of_frame hf h hfacts ?_ ?_⟩
  · intro m hm
    rw [mem_single_msg hm]
    obtain ⟨w, hw, hch⟩ := hp.commit_chosen
    have hcl := hp.commit_le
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

theorem step_sendCommits (h : Inv s VL) (hstep : sendCommits p s s') : StepInv s s' VL := by
  obtain ⟨_, hms, hps⟩ := hstep
  have hp := h.procFacts p
  have hsv : ∀ (L : List Cmd) v cn, Msg.startView L v cn ∉
      [Msg.commit (s.procs p).viewNum (s.procs p).commitNum] := by simp
  have hf : Frame s s' VL VL p [.commit (s.procs p).viewNum (s.procs p).commitNum] :=
    frame_same (congrFun hps p) (fun q _ => congrFun hps q) hms (Progress.refl _)
      (by simp) hsv (by simp)
  have hfacts : ProcFacts s' VL p := by
    by_cases hall : ∃ q : Fin c.numProcesses, q ≠ p
    · -- `p` is unchanged, so its facts carry over as for any other process.
      have hp' := h.procFacts p
      obtain ⟨L, hsl, hL⟩ := hp'.start_log
      obtain ⟨w, hw, hch⟩ := hp'.commit_chosen
      refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [congrFun hps p]
      · exact hp'.not_recovering
      · exact hp'.lav_le_view
      · exact hp'.normal_iff
      · exact hp'.log_prefix
      · exact hp'.leader_log
      · exact ⟨L, hf.startLog hsl, hL⟩
      · exact hp'.commit_le
      · exact ⟨w, hw, hf.chosen hch⟩
      · intro hst L' cn' lav' hd
        rcases hf.mem_cases hd with hd | hd
        · exact hp'.no_dvc hst _ _ _ hd
        · simp at hd
      · intro w' hs' hmod
        rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
        · exact hp'.leader_started w' hs' hmod
        · simp at hsv'
    · have hp' := h.procFacts p
      obtain ⟨L, hsl, hL⟩ := hp'.start_log
      obtain ⟨w, hw, hch⟩ := hp'.commit_chosen
      refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [congrFun hps p]
      · exact hp'.not_recovering
      · exact hp'.lav_le_view
      · exact hp'.normal_iff
      · exact hp'.log_prefix
      · exact hp'.leader_log
      · exact ⟨L, hf.startLog hsl, hL⟩
      · exact hp'.commit_le
      · exact ⟨w, hw, hf.chosen hch⟩
      · intro hst L' cn' lav' hd
        rcases hf.mem_cases hd with hd | hd
        · exact hp'.no_dvc hst _ _ _ hd
        · simp at hd
      · intro w' hs' hmod
        rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
        · exact hp'.leader_started w' hs' hmod
        · simp at hsv'
  refine ⟨VL, p, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv)⟩
  intro m hm
  rw [mem_single_msg hm]
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  exact ⟨w, Nat.le_trans hw hp.lav_le_view, hf.chosen hch⟩

theorem step_advanceCommit (h : Inv s VL) (hn : (s.procs p).status = .normal)
    (hl : isLeader s p) (hstep : advanceCommit p s s') : StepInv s s' VL := by
  obtain ⟨logNum, h1, h2, hmaj, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hl' : (s.procs p).viewNum % c.numProcesses = p.val := hl
  have hlav : (s.procs p).lastActiveViewNum = (s.procs p).viewNum := hp.normal_iff.mp hn
  have hlog : (s.procs p).log = VL (s.procs p).viewNum := by
    rw [← hlav]
    exact hp.leader_log (by rw [hlav]; exact hl')
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hstarted : Started s (s.procs p).viewNum := hlav ▸ startLog_started hsl
  have hms' : s'.msgs = s.msgs ++ [] := by rw [hms, List.append_nil]
  have hf : Frame s s' VL VL p [] :=
    frame_same hself hother hms' ⟨Nat.le_refl _, Nat.le_refl _, fun _ => prefix_self _⟩
      (by simp) (by simp) (by simp)
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lav_le_view
    · exact hp.normal_iff
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact h2
    · refine ⟨(s.procs p).viewNum, Nat.le_of_eq hlav.symm, Or.inr ⟨hf.started hstarted, ?_, ?_⟩⟩
      · show logNum ≤ (VL (s.procs p).viewNum).length
        rw [← hlog]
        exact h2
      · rw [hms]
        exact hmaj
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hmod
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hmod
      · simp at hsv
  exact ⟨VL, p, _, hf, inv_of_frame hf h hfacts (by simp) (nodup_same hf h (by simp))⟩

theorem step_acceptPrepare (h : Inv s VL) (hn : (s.procs p).status = .normal)
    (hnl : ¬ isLeader s p) (hstep : acceptPrepare p s s') : StepInv s s' VL := by
  obtain ⟨cmd, v, cn, ln, hmem, hv, hln, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hnl' : (s.procs p).viewNum % c.numProcesses ≠ p.val := hnl
  have hlav : (s.procs p).lastActiveViewNum = (s.procs p).viewNum := hp.normal_iff.mp hn
  obtain ⟨hsv, _, hl, hget, hlt, w, hw, hch⟩ := h.msg_inv _ hmem
  subst hv
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  obtain ⟨w₀, hw₀, hch₀⟩ := hp.commit_chosen
  have hcl := hp.commit_le
  have hsv' : ∀ (L : List Cmd) v cn, Msg.startView L v cn ∉
      [Msg.prepareOk p.val (s.procs p).viewNum ((s.procs p).log.length + 1)] := by simp
  have hf : Frame s s' VL VL p
      [.prepareOk p.val (s.procs p).viewNum ((s.procs p).log.length + 1)] :=
    frame_same hself hother hms ⟨Nat.le_refl _, Nat.le_refl _, fun _ => List.prefix_append _ _⟩
      (by
        intro q w k hm
        simp only [List.mem_singleton, Msg.prepareOk.injEq] at hm
        exact ⟨hm.1, Nat.le_of_eq hm.2.1.symm⟩) hsv' (by simp)
  have hnewlog : (s.procs p).log ++ [cmd] <+: VL (s.procs p).viewNum := by
    apply prefix_concat_of_getElem? (hlav ▸ hp.log_prefix)
    rw [show (s.procs p).log.length = ln - 1 by omega]
    exact hget
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lav_le_view
    · exact hp.normal_iff
    · show (s.procs p).log ++ [cmd] <+: VL (s.procs p).lastActiveViewNum
      rw [hlav]
      exact hnewlog
    · intro hmod
      exact absurd (hlav ▸ hmod) hnl'
    · exact ⟨L, hf.startLog hsl, hL.trans (List.prefix_append _ _)⟩
    · show max cn (s.procs p).commitNum ≤ ((s.procs p).log ++ [cmd]).length
      simp only [List.length_append, List.length_singleton]
      exact Nat.max_le.mpr ⟨by omega, by omega⟩
    · show ∃ w ≤ (s.procs p).lastActiveViewNum, Chosen s' VL w (max cn (s.procs p).commitNum)
      rcases Nat.le_total cn (s.procs p).commitNum with hle | hle
      · rw [Nat.max_eq_right hle]
        exact ⟨w₀, hw₀, hf.chosen hch₀⟩
      · rw [Nat.max_eq_left hle]
        exact ⟨w, by omega, hf.chosen hch⟩
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hmod
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hmod
      · simp at hsv
  refine ⟨VL, p, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv')⟩
  intro m hm
  rw [mem_single_msg hm]
  refine ⟨p, rfl, fun e => hnl' e.symm, hf.started hsv, by omega, ?_, ?_⟩
  · rw [hself]
    show (s.procs p).viewNum ≤ (s.procs p).lastActiveViewNum
    omega
  · rw [hself]
    intro _
    show (s.procs p).log.length + 1 ≤ ((s.procs p).log ++ [cmd]).length
    simp

theorem step_acceptCommit (h : Inv s VL) (hn : (s.procs p).status = .normal)
    (hstep : acceptCommit p s s') : StepInv s s' VL := by
  obtain ⟨v, cn, hmem, hv, hlen, _, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  have hlav : (s.procs p).lastActiveViewNum = (s.procs p).viewNum := hp.normal_iff.mp hn
  obtain ⟨w, hw, hch⟩ := h.msg_inv _ hmem
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hms' : s'.msgs = s.msgs ++ [] := by rw [hms, List.append_nil]
  have hf : Frame s s' VL VL p [] :=
    frame_same hself hother hms' ⟨Nat.le_refl _, Nat.le_refl _, fun _ => prefix_self _⟩
      (by simp) (by simp) (by simp)
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · exact hp.not_recovering
    · exact hp.lav_le_view
    · exact hp.normal_iff
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact hlen
    · exact ⟨w, by show w ≤ (s.procs p).lastActiveViewNum; omega, hf.chosen hch⟩
    · intro hst
      exact absurd (hn.symm.trans hst) (by simp)
    · intro w' hs' hmod
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv⟩
      · exact hp.leader_started w' hs' hmod
      · simp at hsv
  exact ⟨VL, p, _, hf, inv_of_frame hf h hfacts (by simp) (nodup_same hf h (by simp))⟩

/-! ## View change -/

theorem step_sendStartViewChange (h : Inv s VL) {newViewNum : Nat}
    (hstep : sendStartViewChange p newViewNum s s') : StepInv s s' VL := by
  obtain ⟨hgt, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  have hlv := hp.lav_le_view
  have hsv : ∀ (L : List Cmd) v cn, Msg.startView L v cn ∉ [Msg.startViewChange p.val newViewNum] := by simp
  have hf : Frame s s' VL VL p [.startViewChange p.val newViewNum] :=
    frame_same hself hother hms ⟨Nat.le_of_lt hgt, Nat.le_refl _, fun _ => prefix_self _⟩
      (by simp) hsv (by simp)
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · show Status.viewChange ≠ .recovering
      simp
    · show (s.procs p).lastActiveViewNum ≤ newViewNum
      omega
    · show Status.viewChange = .normal ↔ (s.procs p).lastActiveViewNum = newViewNum
      constructor
      · intro e
        cases e
      · intro e
        omega
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact hp.commit_le
    · exact ⟨w, hw, hf.chosen hch⟩
    · show Status.viewChange = .viewChange →
        ∀ L' cn' lav', Msg.doViewChange p.val newViewNum L' cn' lav' ∉ s'.msgs
      intro _ L' cn' lav' hd
      rcases hf.mem_cases hd with hd | hd
      · obtain ⟨p', hp', _, hview, _⟩ := h.msg_inv _ hd
        have hpp : p' = p := Fin.ext hp'
        subst hpp
        omega
      · simp at hd
    · intro w' hs' hmod
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · exact hp.leader_started w' hs' hmod
      · simp at hsv'
  exact ⟨VL, p, _, hf, inv_of_frame hf h hfacts (by intro m hm; rw [mem_single_msg hm]; trivial)
    (nodup_same hf h hsv)⟩

theorem step_sendDoViewChange (h : Inv s VL) (hst : (s.procs p).status = .viewChange)
    (hps : s'.procs = update s.procs p { s.procs p with status := .doViewChangeSent })
    (hms : s'.msgs = s.msgs ++ [doViewChangeOf p (s.procs p)]) : StepInv s s' VL := by
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  have hlv := hp.lav_le_view
  have hne : (s.procs p).lastActiveViewNum ≠ (s.procs p).viewNum := by
    intro e
    have := hp.normal_iff.mpr e
    rw [hst] at this
    cases this
  have hno := hp.no_dvc hst
  simp only [doViewChangeOf] at hms
  have hsv : ∀ (L' : List Cmd) v cn, Msg.startView L' v cn ∉ [Msg.doViewChange p.val (s.procs p).viewNum
      (s.procs p).log (s.procs p).commitNum (s.procs p).lastActiveViewNum] := by simp
  have hf : Frame s s' VL VL p [.doViewChange p.val (s.procs p).viewNum
      (s.procs p).log (s.procs p).commitNum (s.procs p).lastActiveViewNum] := {
    msgs := hms
    other := hother
    progress := by
      rw [hself]
      exact ⟨Nat.le_refl _, Nat.le_refl _, fun _ => prefix_self _⟩
    vl_grow := fun _ _ => prefix_self _
    vl_change := fun _ h => absurd rfl h
    new_ok := by intro q w k hm; simp at hm
    new_sv := fun L v cn hm => absurd hm (hsv L v cn)
    new_dvc := by
      intro q v L' cn lav hm
      simp only [List.mem_singleton, Msg.doViewChange.injEq] at hm
      obtain ⟨rfl, rfl, rfl, rfl, rfl⟩ := hm
      refine ⟨rfl, hno, ?_⟩
      intro L'' cn' lav' hm'
      simp only [List.mem_singleton, Msg.doViewChange.injEq] at hm'
      exact ⟨hm'.2.2.1, hm'.2.2.2.1, hm'.2.2.2.2⟩ }
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · show Status.doViewChangeSent ≠ .recovering
      simp
    · exact hp.lav_le_view
    · show Status.doViewChangeSent = .normal ↔
        (s.procs p).lastActiveViewNum = (s.procs p).viewNum
      constructor
      · intro e
        cases e
      · intro e
        exact absurd e hne
    · exact hp.log_prefix
    · exact hp.leader_log
    · exact ⟨L, hf.startLog hsl, hL⟩
    · exact hp.commit_le
    · exact ⟨w, hw, hf.chosen hch⟩
    · intro e
      cases e
    · intro w' hs' hmod
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · exact hp.leader_started w' hs' hmod
      · simp at hsv'
  refine ⟨VL, p, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv)⟩
  intro m hm
  rw [mem_single_msg hm]
  refine ⟨p, rfl, by omega, ?_, hp.log_prefix, hp.leader_log, ⟨L, hf.startLog hsl, hL⟩,
    hp.commit_le, ⟨w, hw, hf.chosen hch⟩, ?_, ?_, ?_⟩
  · rw [hself]
    exact Nat.le_refl _
  · intro w' k hok _
    rcases hf.mem_cases hok with hok | hok
    · obtain ⟨p', hp', _, _, _, hwl, hlog⟩ := h.msg_inv _ hok
      have hpp : p' = p := Fin.ext hp'
      subst hpp
      exact ⟨hwl, fun e => hlog e.symm⟩
    · simp at hok
  · intro w' hs' hmod _
    rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
    · exact hp.leader_started w' hs' hmod
    · simp at hsv'
  · intro L' cn' lav' hd
    rcases hf.mem_cases hd with hd | hd
    · exact absurd hd (hno _ _ _)
    · simp only [List.mem_singleton, Msg.doViewChange.injEq] at hd
      exact ⟨hd.2.2.1, hd.2.2.2.1, hd.2.2.2.2⟩

/-- A process that may take a START-VIEW or DO-VIEW-CHANGE quorum for `v` was last normal below `v`. -/
theorem lav_lt_of_cond (h : Inv s VL) {v : Nat}
    (hcond : v > (s.procs p).viewNum ∨
      ((s.procs p).status ≠ .normal ∧ v = (s.procs p).viewNum)) :
    (s.procs p).lastActiveViewNum < v ∧ (s.procs p).viewNum ≤ v := by
  have hlv := h.lav_le_view p
  rcases hcond with hgt | ⟨hnn, rfl⟩
  · exact ⟨by omega, by omega⟩
  · refine ⟨?_, Nat.le_refl _⟩
    have : (s.procs p).lastActiveViewNum ≠ (s.procs p).viewNum :=
      fun e => hnn ((h.normal_iff p).mpr e)
    omega

theorem step_startView (h : Inv s VL) {L : List Cmd} {v cn : Nat}
    (hmem : Msg.startView L v cn ∈ s.msgs)
    (hcond : v > (s.procs p).viewNum ∨
      ((s.procs p).status ≠ .normal ∧ v = (s.procs p).viewNum))
    (hstep : updateBasedOnStartView p L v cn s s') : StepInv s s' VL := by
  obtain ⟨hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  obtain ⟨hlt, hvle⟩ := lav_lt_of_cond h hcond
  have hstarted : Started s v := Or.inr ⟨L, cn, hmem⟩
  have hvp : v % c.numProcesses ≠ p.val := by
    intro e
    have := hp.leader_started v hstarted e
    omega
  obtain ⟨_, hLv, _, Q, hQ, _, d, lavd, hd, _⟩ := h.msg_inv _ hmem
  obtain ⟨_, _, hlavd, _, _, _, _, hcnL, ⟨w, hw, hch⟩, _⟩ := h.msg_inv _ (hQ _ hd).1
  obtain ⟨w₀, hw₀, hch₀⟩ := hp.commit_chosen
  have hsl : StartLog s v L := Or.inr ⟨cn, hmem⟩
  have hcommit : (s.procs p).commitNum ≤ L.length := by
    have hpre := chosen_prefix h v w₀ _ L hch₀ (by omega) hsl
    have := hpre.length_le
    rw [chosen_take_length hch₀] at this
    exact this
  have hnewmem : ∀ m ∈ (List.range (L.length - cn)).map
      (fun i => (Msg.prepareOk p.val v (cn + 1 + i) : Msg Cmd)),
      ∃ i, i < L.length - cn ∧ m = (Msg.prepareOk p.val v (cn + 1 + i) : Msg Cmd) := by
    intro m hm
    obtain ⟨i, hi, rfl⟩ := List.mem_map.mp hm
    exact ⟨i, List.mem_range.mp hi, rfl⟩
  have hsv : ∀ (L' : List Cmd) v' cn', Msg.startView L' v' cn' ∉ (List.range (L.length - cn)).map
      (fun i => Msg.prepareOk p.val v (cn + 1 + i)) := by
    intro L' v' cn' hm
    obtain ⟨i, _, he⟩ := hnewmem _ hm
    cases he
  have hf : Frame s s' VL VL p ((List.range (L.length - cn)).map
      (fun i => Msg.prepareOk p.val v (cn + 1 + i))) := by
    refine frame_same hself hother hms ⟨hvle,
      (show (s.procs p).lastActiveViewNum ≤ v by omega),
      fun e => absurd (show v = (s.procs p).lastActiveViewNum from e) (by omega)⟩ ?_ hsv ?_
    · intro q w' k hm
      obtain ⟨i, _, he⟩ := hnewmem _ hm
      simp only [Msg.prepareOk.injEq] at he
      exact ⟨he.1, he.2.1 ▸ hvle⟩
    · intro q v' L' cn' lav' hm
      obtain ⟨i, _, he⟩ := hnewmem _ hm
      cases he
  have hfacts : ProcFacts s' VL p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · show Status.normal ≠ .recovering
      simp
    · exact Nat.le_refl v
    · show Status.normal = .normal ↔ v = v
      simp
    · exact hLv
    · intro hmod
      exact absurd hmod hvp
    · exact ⟨L, hf.startLog hsl, prefix_self _⟩
    · exact Nat.max_le.mpr ⟨hcnL, hcommit⟩
    · show ∃ w ≤ v, Chosen s' VL w (max cn (s.procs p).commitNum)
      rcases Nat.le_total cn (s.procs p).commitNum with hle | hle
      · rw [Nat.max_eq_right hle]
        exact ⟨w₀, by omega, hf.chosen hch₀⟩
      · rw [Nat.max_eq_left hle]
        exact ⟨w, by omega, hf.chosen hch⟩
    · intro e
      cases e
    · intro w' hs' hmod
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · have := hp.leader_started w' hs' hmod
        show w' ≤ v
        omega
      · exact absurd hsv' (hsv _ _ _)
  refine ⟨VL, p, _, hf, inv_of_frame hf h hfacts ?_ (nodup_same hf h hsv)⟩
  intro m hm
  obtain ⟨i, hi, rfl⟩ := hnewmem m hm
  refine ⟨p, rfl, fun e => hvp e.symm, hf.started hstarted, ?_, ?_, ?_⟩
  · have := hLv.length_le
    omega
  · rw [hself]
    exact Nat.le_refl v
  · rw [hself]
    intro _
    show cn + 1 + i ≤ L.length
    omega

theorem step_recvMajorityDoViewChange (h : Inv s VL) {v : Nat}
    (hcond : v > (s.procs p).viewNum ∨
      ((s.procs p).status ≠ .normal ∧ v = (s.procs p).viewNum))
    (hvp : v % c.numProcesses = p.val) (hstep : recvMajorityDoViewChange p v s s') :
    StepInv s s' VL := by
  obtain ⟨hcard, d, L, cn, lavd, hd, hmax, hps, hms⟩ := hstep
  obtain ⟨hself, hother⟩ := procs_of_update hps
  have hp := h.procFacts p
  obtain ⟨hlt, hvle⟩ := lav_lt_of_cond h hcond
  have hns : ¬ Started s v := by
    intro hs
    have := hp.leader_started v hs hvp
    omega
  obtain ⟨_, _, hlavd, _, hLpre, _, ⟨L₀, hsl₀, _⟩, hcnL, ⟨w, hw, hch⟩, _⟩ := h.msg_inv _ hd
  obtain ⟨VL', hVLv, hVLu⟩ : ∃ VL' : Nat → List Cmd,
      VL' v = L ∧ ∀ u, u ≠ v → VL' u = VL u :=
    ⟨update VL v L, by simp [update], fun u hu => by simp [update, hu]⟩
  have hf : Frame s s' VL VL' p [.startView L v cn] := {
    msgs := hms
    other := hother
    progress := by
      rw [hself]
      exact ⟨hvle, by show (s.procs p).lastActiveViewNum ≤ v; omega,
        fun e => absurd e (by show ¬ v = (s.procs p).lastActiveViewNum; omega)⟩
    vl_grow := by
      intro u hs
      have hu : u ≠ v := fun e => hns (e ▸ hs)
      rw [hVLu u hu]
      exact prefix_self _
    vl_change := by
      intro u hne
      by_cases hu : u = v
      · subst hu
        exact ⟨hvp, hvle⟩
      · exact absurd (hVLu u hu) hne
    new_ok := by intro q w k hm; simp at hm
    new_sv := by
      intro L' v' cn' hm
      simp only [List.mem_singleton, Msg.startView.injEq] at hm
      obtain ⟨rfl, rfl, rfl⟩ := hm
      refine ⟨hvp, hvle, hns, ?_⟩
      intro L'' cn'' hm'
      simp only [List.mem_singleton, Msg.startView.injEq] at hm'
      exact ⟨hm'.1, hm'.2.2⟩
    new_dvc := by intro q v L cn lav hm; simp at hm }
  have hsvmem : Msg.startView L v cn ∈ s'.msgs := hf.mem_new (List.mem_singleton_self _)
  have hfacts : ProcFacts s' VL' p := by
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [hself]
    · show Status.normal ≠ .recovering
      simp
    · exact Nat.le_refl v
    · show Status.normal = .normal ↔ v = v
      simp
    · show L <+: VL' v
      rw [hVLv]
      exact prefix_self _
    · intro _
      show L = VL' v
      rw [hVLv]
    · exact ⟨L, Or.inr ⟨cn, hsvmem⟩, prefix_self _⟩
    · exact hcnL
    · exact ⟨w, by show w ≤ v; omega, hf.chosen hch⟩
    · intro e
      cases e
    · intro w' hs' hmod
      show w' ≤ v
      rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
      · have := hp.leader_started w' hs' hmod
        omega
      · simp only [List.mem_singleton, Msg.startView.injEq] at hsv'
        omega
  refine ⟨VL', p, _, hf, inv_of_frame hf h hfacts ?_ ?_⟩
  · intro m hm
    rw [mem_single_msg hm]
    refine ⟨by omega, by rw [hVLv]; exact prefix_self _, ?_,
      s.msgs.filter (isDoViewChangeFor v), ?_, hcard, d, lavd, ?_, ?_⟩
    · intro L' cn' hsv
      rcases hf.mem_cases hsv with hsv | hsv
      · exact absurd (Or.inr ⟨L', cn', hsv⟩) hns
      · simp only [List.mem_singleton, Msg.startView.injEq] at hsv
        exact ⟨hsv.1, hsv.2.2⟩
    · intro m hm
      obtain ⟨hm, hf'⟩ := List.mem_filter.mp hm
      exact ⟨hf.mem hm, hf'⟩
    · exact List.mem_filter.mpr ⟨hd, by simp [isDoViewChangeFor]⟩
    · intro q L₂ cn₂ lav₂ hm
      exact hmax q L₂ cn₂ lav₂ (List.mem_filter.mp hm).1
  · intro u hs
    rcases hf.started_cases hs with hs | ⟨_, _, hsv'⟩
    · have hu : u ≠ v := fun e => hns (e ▸ hs)
      rw [hVLu u hu]
      exact h.started_nodup u hs
    · simp only [List.mem_singleton, Msg.startView.injEq] at hsv'
      obtain ⟨_, rfl, _⟩ := hsv'
      rw [hVLv]
      exact hLpre.sublist.nodup (h.started_nodup _ (startLog_started hsl₀))

end steps

/-! ## The invariant is inductive -/

theorem inv_step (h0 : c.maxFailures = 0) {s s' : Sys c Cmd} {VL : Nat → List Cmd}
    (h : Inv s VL) (hstep : VRNext s s') : StepInv s s' VL := by
  rcases hstep with ⟨p, hn, hop⟩ | ⟨p, _, hvc⟩ | ⟨p, _, v, _, hcond, hvp, hrecv⟩ |
      ⟨_, p, _, hfail⟩ | ⟨p, hrec, _⟩
  · rcases hop with ⟨hl, hstep⟩ | ⟨_, hstep⟩ | ⟨hl, hstep⟩ | ⟨hnl, hstep | hstep⟩ | hstep
    · exact step_sendPrepares h hn hl hstep
    · exact step_sendCommits h hstep
    · exact step_advanceCommit h hn hl hstep
    · exact step_acceptPrepare h hn hnl hstep
    · exact step_acceptCommit h hn hstep
    · obtain ⟨_, _, hmem, _⟩ := hstep
      exact (h.msg_inv _ hmem).elim
  · rcases hvc with ⟨_, _, _, hstep⟩ | ⟨hst, _, hms, hps⟩ | ⟨_, _, _, _, hstep⟩ |
        ⟨L, v, cn, hmem, hcond, hstep⟩
    · exact step_sendStartViewChange h hstep
    · exact step_sendDoViewChange h hst hps hms
    · exact step_sendStartViewChange h hstep
    · exact step_startView h hmem hcond hstep
  · exact step_recvMajorityDoViewChange h (hcond.imp id fun h => ⟨h.2, h.1⟩) hvp hrecv
  · have := hfail.1
    omega
  · exact absurd hrec (h.not_recovering p)

theorem inv_init {s : State c Cmd} (h : Init s) : Inv s.toSys (fun _ => []) := by
  obtain ⟨hm, hp, _⟩ := h
  have hprocs : ∀ p, s.toSys.procs p = initProc := fun p => congrFun hp p
  have hmsgs : ∀ m, m ∉ s.toSys.msgs := by
    intro m hmem
    have : m ∈ s.msgs := hmem
    rw [hm] at this
    cases this
  have hstarted : ∀ v, Started s.toSys v → v = 0 := by
    intro v hs
    rcases hs with hs | ⟨L, cn, hmem⟩
    · exact hs
    · exact absurd hmem (hmsgs _)
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; exact prefix_self _
  · intro p _; rw [hprocs]; rfl
  · intro p; rw [hprocs]; exact ⟨[], Or.inl ⟨rfl, rfl⟩, prefix_self _⟩
  · intro p; rw [hprocs]; simp [initProc]
  · intro p; rw [hprocs]; exact ⟨0, Nat.le_refl _, Or.inl rfl⟩
  · intro p; rw [hprocs]; intro hst; simp [initProc] at hst
  · intro p w hs _; rw [hprocs, hstarted w hs]; exact Nat.le_refl _
  · intro v _; exact List.nodup_nil
  · intro m hmem; exact absurd hmem (hmsgs _)

end VsrTla
