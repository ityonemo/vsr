/-
What a step preserves for free. Every step changes one replica `p`, only
adds messages, and only extends view logs. Given the conditions of `Frame`,
the invariant still holds for the messages already sent and for the other
replicas, so each action only has to establish it for `p` and for the
messages it sends (`inv_of_frame`).
-/

import Vrr.Invariant

set_option linter.unusedSectionVars false

namespace Vrr

open VsrTla (card update take_eq_of_prefix getElem?_of_prefix prefix_self)

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/--
A replica only moves forward: its view, last normal view and commit-number
grow, and its log only grows while its last normal view stays.
-/
structure Progress (ps ps' : ProcState Cmd) : Prop where
  view : ps.viewNum ≤ ps'.viewNum
  lnv : ps.lastNormalView ≤ ps'.lastNormalView
  log : ps'.lastNormalView = ps.lastNormalView → ps.log <+: ps'.log
  commit : ps.commitNum ≤ ps'.commitNum

theorem Progress.refl (ps : ProcState Cmd) : Progress ps ps :=
  ⟨Nat.le_refl _, Nat.le_refl _, fun _ => prefix_self _, Nat.le_refl _⟩

/-- A step by replica `p` from `s` to `s'` that sends `new`, with view logs going from `VL` to `VL'`. -/
structure Frame (s s' : Sys c Cmd) (VL VL' : Nat → List Cmd) (p : Replica c)
    (new : List (Msg Cmd)) : Prop where
  msgs : s'.msgs = s.msgs ++ new
  other : ∀ q, q ≠ p → s'.procs q = s.procs q
  progress : Progress (s.procs p) (s'.procs p)
  vl_grow : ∀ u, Started s u → VL u <+: VL' u
  /-- Only `p` changes a view log, of a view it is primary of, not below its view. -/
  vl_change : ∀ u, VL' u ≠ VL u → primary c u = p ∧ (s.procs p).viewNum ≤ u
  new_ok : ∀ v n q, Msg.prepareOk v n q ∈ new → q = p.val ∧ (s.procs p).viewNum ≤ v
  new_sv : ∀ v L k, Msg.startView v L k ∈ new →
    primary c v = p ∧ (s.procs p).viewNum ≤ v ∧ ¬ Started s v ∧
      ∀ L' k', Msg.startView v L' k' ∈ new → L' = L ∧ k' = k
  new_dvc : ∀ v L lnv k q, Msg.doViewChange v L lnv k q ∈ new →
    q = p.val ∧ (∀ L' lnv' k', Msg.doViewChange v L' lnv' k' q ∉ s.msgs) ∧
      ∀ L' lnv' k', Msg.doViewChange v L' lnv' k' q ∈ new → L' = L ∧ lnv' = lnv ∧ k' = k

/-- The invariant's facts about one replica. -/
structure ProcFacts (s : Sys c Cmd) (VL : Nat → List Cmd) (p : Replica c) : Prop where
  not_recovering : (s.procs p).status ≠ .recovering
  lnv_le_view : (s.procs p).lastNormalView ≤ (s.procs p).viewNum
  normal_iff : (s.procs p).status = .normal ↔ (s.procs p).lastNormalView = (s.procs p).viewNum
  log_prefix : (s.procs p).log <+: VL (s.procs p).lastNormalView
  leader_log : primary c (s.procs p).lastNormalView = p →
    (s.procs p).log = VL (s.procs p).lastNormalView
  start_log : ∃ L, StartLog s (s.procs p).lastNormalView L ∧ L <+: (s.procs p).log
  commit_le : (s.procs p).commitNum ≤ (s.procs p).log.length
  commit_chosen : ∃ w ≤ (s.procs p).lastNormalView, Chosen s VL w (s.procs p).commitNum
  no_dvc : (s.procs p).status = .viewChange → (s.procs p).dvcSent = false →
    ∀ L lnv k, Msg.doViewChange (s.procs p).viewNum L lnv k p.val ∉ s.msgs
  own_dvc : (s.procs p).status = .viewChange → (s.procs p).dvcSent = true →
    ∃ k ≥ (s.procs p).commitNum,
      Msg.doViewChange (s.procs p).viewNum (s.procs p).log (s.procs p).lastNormalView k p.val ∈
        s.msgs
  leader_started : ∀ w, Started s w → primary c w = p → w ≤ (s.procs p).lastNormalView

theorem Inv.procFacts {s : Sys c Cmd} {VL : Nat → List Cmd} (h : Inv s VL) (p : Replica c) :
    ProcFacts s VL p :=
  ⟨h.not_recovering p, h.lnv_le_view p, h.normal_iff p, h.log_prefix p, h.leader_log p,
    h.start_log p, h.commit_le p, h.commit_chosen p, h.no_dvc p, h.own_dvc p,
    h.leader_started p⟩

section frame

variable {s s' : Sys c Cmd} {VL VL' : Nat → List Cmd} {p : Replica c} {new : List (Msg Cmd)}

theorem Frame.mem (hf : Frame s s' VL VL' p new) {m : Msg Cmd} (hm : m ∈ s.msgs) :
    m ∈ s'.msgs := by
  rw [hf.msgs]
  exact List.mem_append_left _ hm

theorem Frame.mem_new (hf : Frame s s' VL VL' p new) {m : Msg Cmd} (hm : m ∈ new) :
    m ∈ s'.msgs := by
  rw [hf.msgs]
  exact List.mem_append_right _ hm

theorem Frame.mem_cases (hf : Frame s s' VL VL' p new) {m : Msg Cmd} (hm : m ∈ s'.msgs) :
    m ∈ s.msgs ∨ m ∈ new := by
  rw [hf.msgs] at hm
  exact List.mem_append.mp hm

theorem Frame.started (hf : Frame s s' VL VL' p new) {v : Nat} (h : Started s v) :
    Started s' v := by
  rcases h with h | ⟨L, k, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨L, k, hf.mem h⟩

theorem Frame.started_cases (hf : Frame s s' VL VL' p new) {v : Nat} (h : Started s' v) :
    Started s v ∨ ∃ L k, Msg.startView v L k ∈ new := by
  rcases h with h | ⟨L, k, h⟩
  · exact Or.inl (Or.inl h)
  · rcases hf.mem_cases h with h | h
    · exact Or.inl (Or.inr ⟨L, k, h⟩)
    · exact Or.inr ⟨L, k, h⟩

theorem Frame.startLog (hf : Frame s s' VL VL' p new) {v : Nat} {L : List Cmd}
    (h : StartLog s v L) : StartLog s' v L := by
  rcases h with h | ⟨k, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨k, hf.mem h⟩

theorem Frame.procs_progress (hf : Frame s s' VL VL' p new) (q : Replica c) :
    Progress (s.procs q) (s'.procs q) := by
  by_cases hq : q = p
  · subst hq
    exact hf.progress
  · rw [hf.other q hq]
    exact Progress.refl _

theorem Frame.chosen (hf : Frame s s' VL VL' p new) {w k : Nat} (h : Chosen s VL w k) :
    Chosen s' VL' w k := by
  rcases h with h | ⟨hs, hk, hc⟩
  · exact Or.inl h
  · exact Or.inr ⟨hf.started hs, Nat.le_trans hk (hf.vl_grow w hs).length_le,
      Nat.le_trans hc (ackers_append hf.msgs _ _ _)⟩

theorem Frame.take_eq (hf : Frame s s' VL VL' p new) {w k : Nat} (h : Chosen s VL w k) :
    (VL' w).take k = (VL w).take k := by
  rcases h with rfl | ⟨hs, hk, _⟩
  · simp
  · exact take_eq_of_prefix (hf.vl_grow w hs) hk

/-- The view log of a view led by a replica whose view has passed it no longer changes. -/
theorem Frame.vl_frozen (hf : Frame s s' VL VL' p new) {u : Nat} {q : Replica c}
    (hq : primary c u = q) (hlt : u < (s.procs q).viewNum) : VL' u = VL u := by
  apply Classical.byContradiction
  intro hne
  obtain ⟨hpu, hle⟩ := hf.vl_change u hne
  have : q = p := hq.symm.trans hpu
  subst this
  omega

/-- The messages already sent still satisfy the invariant. -/
theorem Frame.msgInv (hf : Frame s s' VL VL' p new) (h : Inv s VL) {m : Msg Cmd}
    (hm : m ∈ s.msgs) : MsgInv s' VL' m := by
  have hinv := h.msg_inv m hm
  cases m with
  | prepare v cmd n k =>
    obtain ⟨hs, h1, hl, hget, hlt, w, hw, hch⟩ := hinv
    have hpre := hf.vl_grow v hs
    refine ⟨hf.started hs, h1, Nat.le_trans hl hpre.length_le, ?_, hlt, w, hw, hf.chosen hch⟩
    rw [getElem?_of_prefix hpre (by omega)]
    exact hget
  | prepareOk v n q =>
    obtain ⟨p', rfl, hs, hn, hvl, hlog⟩ := hinv
    have pr := hf.procs_progress p'
    refine ⟨p', rfl, hf.started hs, Nat.le_trans hn (hf.vl_grow v hs).length_le,
      Nat.le_trans hvl pr.lnv, ?_⟩
    intro heq
    have hl : (s.procs p').lastNormalView = v := by
      have := pr.lnv
      omega
    exact Nat.le_trans (hlog hl) (pr.log (by omega)).length_le
  | commit v k =>
    obtain ⟨hs, w, hw, hch⟩ := hinv
    exact ⟨hf.started hs, w, hw, hf.chosen hch⟩
  | startViewChange _ _ => trivial
  | doViewChange v L lnv k q =>
    obtain ⟨p', rfl, hlt, hview, hpre, hlead, ⟨L₀, hsl, hL₀⟩, hk, ⟨w, hw, hch⟩, hhist,
      hleader, huniq⟩ := hinv
    have pr := hf.procs_progress p'
    have hls : Started s lnv := startLog_started hsl
    refine ⟨p', rfl, hlt, Nat.le_trans hview pr.view, hpre.trans (hf.vl_grow lnv hls), ?_,
      ⟨L₀, hf.startLog hsl, hL₀⟩, hk, ⟨w, hw, hf.chosen hch⟩, ?_, ?_, ?_⟩
    · intro hpl
      rw [hlead hpl, hf.vl_frozen hpl (by omega)]
    · intro w' n hok hw'
      rcases hf.mem_cases hok with hok | hok
      · exact hhist w' n hok hw'
      · obtain ⟨hq, hle⟩ := hf.new_ok _ _ _ hok
        have hpp : p' = p := Fin.ext hq
        subst hpp
        omega
    · intro w' hs' hpw hw'
      rcases hf.started_cases hs' with hs' | ⟨L', k', hsv⟩
      · exact hleader w' hs' hpw hw'
      · obtain ⟨hpw', hle, _, _⟩ := hf.new_sv _ _ _ hsv
        have hpp : p' = p := hpw.symm.trans hpw'
        subst hpp
        omega
    · intro L' lnv' k' hd
      rcases hf.mem_cases hd with hd | hd
      · exact huniq _ _ _ hd
      · obtain ⟨_, hno, _⟩ := hf.new_dvc _ _ _ _ _ hd
        exact absurd hm (hno _ _ _)
  | startView v L k =>
    obtain ⟨hv, hpre, huniq, hk, ⟨w, hw, hch⟩, Q, hQ, hnd, hsize, lnvd, kd, jd, hd, hmax⟩ := hinv
    have hs : Started s v := Or.inr ⟨L, k, hm⟩
    refine ⟨hv, hpre.trans (hf.vl_grow v hs), ?_, hk, ⟨w, hw, hf.chosen hch⟩, Q,
      fun m hmQ => ⟨hf.mem (hQ m hmQ).1, (hQ m hmQ).2⟩, hnd, hsize, lnvd, kd, jd, hd, hmax⟩
    intro L' k' hsv
    rcases hf.mem_cases hsv with hsv | hsv
    · exact huniq _ _ hsv
    · exact absurd hs (hf.new_sv _ _ _ hsv).2.2.1
  | getState _ _ _ => trivial
  | newState v l n k _ =>
    obtain ⟨hs, R, hR, hRn, hln, hl, ⟨L₀, hsl, hL₀⟩, hk, w, hw, hch⟩ := hinv
    exact ⟨hf.started hs, R, hR.trans (hf.vl_grow v hs), hRn, hln, hl,
      ⟨L₀, hf.startLog hsl, hL₀⟩, hk, w, hw, hf.chosen hch⟩
  | recovery _ _ => exact hinv.elim
  | recoveryResponse _ _ _ _ _ => exact hinv.elim

/-- A replica the step leaves alone still satisfies the invariant. -/
theorem Frame.procFacts_of_eq (hf : Frame s s' VL VL' p new) (h : Inv s VL) {q : Replica c}
    (heq : s'.procs q = s.procs q)
    (hvl : ∀ u, primary c u = q → VL' u ≠ VL u → u ≠ (s.procs q).lastNormalView)
    (hdvc : ∀ v L lnv k, Msg.doViewChange v L lnv k q.val ∉ new)
    (hsv : ∀ v L k, Msg.startView v L k ∈ new → primary c v ≠ q) : ProcFacts s' VL' q := by
  have hp := h.procFacts q
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hls : Started s (s.procs q).lastNormalView := startLog_started hsl
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [heq]
  · exact hp.not_recovering
  · exact hp.lnv_le_view
  · exact hp.normal_iff
  · exact hp.log_prefix.trans (hf.vl_grow _ hls)
  · intro hpq
    rw [hp.leader_log hpq]
    apply Eq.symm
    apply Classical.byContradiction
    intro hne
    exact hvl _ hpq hne rfl
  · exact ⟨L, hf.startLog hsl, hL⟩
  · exact hp.commit_le
  · exact ⟨w, hw, hf.chosen hch⟩
  · intro hst hds L' lnv' k' hd
    rcases hf.mem_cases hd with hd | hd
    · exact hp.no_dvc hst hds _ _ _ hd
    · exact hdvc _ _ _ _ hd
  · intro hst hds
    obtain ⟨k, hk, hm⟩ := hp.own_dvc hst hds
    exact ⟨k, hk, hf.mem hm⟩
  · intro w' hs' hpw
    rcases hf.started_cases hs' with hs' | ⟨_, _, hsv'⟩
    · exact hp.leader_started w' hs' hpw
    · exact absurd hpw (hsv _ _ _ hsv')

/-- The replicas other than `p` still satisfy the invariant. -/
theorem Frame.procFacts_other (hf : Frame s s' VL VL' p new) (h : Inv s VL) {q : Replica c}
    (hq : q ≠ p) : ProcFacts s' VL' q := by
  have hqv : q.val ≠ p.val := fun e => hq (Fin.ext e)
  refine hf.procFacts_of_eq h (hf.other q hq) ?_ ?_ ?_
  · intro u hpu hne
    exact absurd (hpu.symm.trans (hf.vl_change u hne).1) hq
  · intro v L lnv k hd
    exact hqv (hf.new_dvc _ _ _ _ _ hd).1
  · intro v L k hsv hpq
    exact hq (hpq.symm.trans (hf.new_sv _ _ _ hsv).1)

/--
The invariant after a step, given what the step has to establish itself:
the facts about `p`, the messages it sends, and duplicate-free view logs.
-/
theorem inv_of_frame (hf : Frame s s' VL VL' p new) (h : Inv s VL) (hp : ProcFacts s' VL' p)
    (hnew : ∀ m ∈ new, MsgInv s' VL' m) (hnd : ∀ v, Started s' v → (VL' v).Nodup) :
    Inv s' VL' := by
  have hfacts : ∀ q, ProcFacts s' VL' q := by
    intro q
    by_cases hq : q = p
    · subst hq
      exact hp
    · exact hf.procFacts_other h hq
  exact ⟨fun q => (hfacts q).not_recovering, fun q => (hfacts q).lnv_le_view,
    fun q => (hfacts q).normal_iff, fun q => (hfacts q).log_prefix,
    fun q => (hfacts q).leader_log, fun q => (hfacts q).start_log,
    fun q => (hfacts q).commit_le, fun q => (hfacts q).commit_chosen,
    fun q => (hfacts q).no_dvc, fun q => (hfacts q).own_dvc,
    fun q => (hfacts q).leader_started, hnd,
    fun m hm => (hf.mem_cases hm).elim (hf.msgInv h) (hnew m)⟩

end frame

end Vrr
