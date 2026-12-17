/-
What a step preserves for free. Every action of `VRNext` changes one
process `p`, only adds messages, and only extends view logs. Given the
conditions of `Frame`, the invariant then still holds for the messages
already sent and for the processes other than `p` (`Frame.msgInv`,
`Frame.procFacts_other`), so each action only has to establish it for `p`
and for the messages it sends (`inv_of_frame`).
-/

import VsrTla.Proofs.Invariant

set_option linter.unusedSectionVars false

namespace VsrTla

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-- A process only moves forward: views grow, and its log only grows while its last normal view stays. -/
structure Progress (ps ps' : ProcState Cmd) : Prop where
  view : ps.viewNum ≤ ps'.viewNum
  lav : ps.lastActiveViewNum ≤ ps'.lastActiveViewNum
  log : ps'.lastActiveViewNum = ps.lastActiveViewNum → ps.log <+: ps'.log

theorem Progress.refl (ps : ProcState Cmd) : Progress ps ps :=
  ⟨Nat.le_refl _, Nat.le_refl _, fun _ => ⟨[], by simp⟩⟩

/--
A step by process `p` from `s` to `s'` that sends `new`, with the view logs
going from `VL` to `VL'`.
-/
structure Frame (s s' : Sys c Cmd) (VL VL' : Nat → List Cmd) (p : Fin c.numProcesses)
    (new : List (Msg Cmd)) : Prop where
  msgs : s'.msgs = s.msgs ++ new
  other : ∀ q, q ≠ p → s'.procs q = s.procs q
  progress : Progress (s.procs p) (s'.procs p)
  vl_grow : ∀ u, Started s u → VL u <+: VL' u
  /-- Only `p` changes a view log, of a view it leads, not below its view. -/
  vl_change : ∀ u, VL' u ≠ VL u → u % c.numProcesses = p.val ∧ (s.procs p).viewNum ≤ u
  new_ok : ∀ q w k, Msg.prepareOk q w k ∈ new → q = p.val ∧ (s.procs p).viewNum ≤ w
  new_sv : ∀ L v cn, Msg.startView L v cn ∈ new →
    v % c.numProcesses = p.val ∧ (s.procs p).viewNum ≤ v ∧ ¬ Started s v ∧
      ∀ L' cn', Msg.startView L' v cn' ∈ new → L' = L ∧ cn' = cn
  new_dvc : ∀ q v L cn lav, Msg.doViewChange q v L cn lav ∈ new →
    q = p.val ∧ (∀ L' cn' lav', Msg.doViewChange q v L' cn' lav' ∉ s.msgs) ∧
      ∀ L' cn' lav', Msg.doViewChange q v L' cn' lav' ∈ new → L' = L ∧ cn' = cn ∧ lav' = lav

/-- The invariant's facts about one process. -/
structure ProcFacts (s : Sys c Cmd) (VL : Nat → List Cmd) (p : Fin c.numProcesses) : Prop where
  not_recovering : (s.procs p).status ≠ .recovering
  lav_le_view : (s.procs p).lastActiveViewNum ≤ (s.procs p).viewNum
  normal_iff :
    (s.procs p).status = .normal ↔ (s.procs p).lastActiveViewNum = (s.procs p).viewNum
  log_prefix : (s.procs p).log <+: VL (s.procs p).lastActiveViewNum
  leader_log : (s.procs p).lastActiveViewNum % c.numProcesses = p.val →
    (s.procs p).log = VL (s.procs p).lastActiveViewNum
  start_log : ∃ L, StartLog s (s.procs p).lastActiveViewNum L ∧ L <+: (s.procs p).log
  commit_le : (s.procs p).commitNum ≤ (s.procs p).log.length
  commit_chosen : ∃ w ≤ (s.procs p).lastActiveViewNum, Chosen s VL w (s.procs p).commitNum
  no_dvc : (s.procs p).status = .viewChange →
    ∀ L cn lav, Msg.doViewChange p.val (s.procs p).viewNum L cn lav ∉ s.msgs
  leader_started : ∀ w, Started s w → w % c.numProcesses = p.val →
    w ≤ (s.procs p).lastActiveViewNum

theorem Inv.procFacts {s : Sys c Cmd} {VL : Nat → List Cmd} (h : Inv s VL)
    (p : Fin c.numProcesses) : ProcFacts s VL p :=
  ⟨h.not_recovering p, h.lav_le_view p, h.normal_iff p, h.log_prefix p, h.leader_log p,
    h.start_log p, h.commit_le p, h.commit_chosen p, h.no_dvc p, h.leader_started p⟩

section frame

variable {s s' : Sys c Cmd} {VL VL' : Nat → List Cmd} {p : Fin c.numProcesses}
  {new : List (Msg Cmd)}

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
  rcases h with h | ⟨L, cn, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨L, cn, hf.mem h⟩

theorem Frame.started_cases (hf : Frame s s' VL VL' p new) {v : Nat} (h : Started s' v) :
    Started s v ∨ ∃ L cn, Msg.startView L v cn ∈ new := by
  rcases h with h | ⟨L, cn, h⟩
  · exact Or.inl (Or.inl h)
  · rcases hf.mem_cases h with h | h
    · exact Or.inl (Or.inr ⟨L, cn, h⟩)
    · exact Or.inr ⟨L, cn, h⟩

theorem Frame.startLog (hf : Frame s s' VL VL' p new) {v : Nat} {L : List Cmd}
    (h : StartLog s v L) : StartLog s' v L := by
  rcases h with h | ⟨cn, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨cn, hf.mem h⟩

theorem Frame.procs_progress (hf : Frame s s' VL VL' p new) (q : Fin c.numProcesses) :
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
  · refine Or.inr ⟨hf.started hs, Nat.le_trans hk (hf.vl_grow w hs).length_le, ?_⟩
    rw [hf.msgs, List.filter_append]
    exact Nat.le_trans hc (card_append_le _ _)

theorem Frame.take_eq (hf : Frame s s' VL VL' p new) {w k : Nat} (h : Chosen s VL w k) :
    (VL' w).take k = (VL w).take k := by
  rcases h with rfl | ⟨hs, hk, _⟩
  · simp
  · exact take_eq_of_prefix (hf.vl_grow w hs) hk

/-- The messages already sent still satisfy the invariant. -/
theorem Frame.msgInv (hf : Frame s s' VL VL' p new) (h : Inv s VL) {m : Msg Cmd}
    (hm : m ∈ s.msgs) : MsgInv s' VL' m := by
  have hinv := h.msg_inv m hm
  cases m with
  | prepare cmd v cn ln =>
    obtain ⟨hs, h1, hl, hget, hlt, w, hw, hch⟩ := hinv
    have hpre := hf.vl_grow v hs
    refine ⟨hf.started hs, h1, Nat.le_trans hl hpre.length_le, ?_, hlt, w, hw, hf.chosen hch⟩
    rw [getElem?_of_prefix hpre (by omega)]
    exact hget
  | prepareOk q w k =>
    obtain ⟨p', rfl, hne, hs, hk, hwl, hlog⟩ := hinv
    have pr := hf.procs_progress p'
    refine ⟨p', rfl, hne, hf.started hs, Nat.le_trans hk (hf.vl_grow w hs).length_le,
      Nat.le_trans hwl pr.lav, ?_⟩
    intro heq
    have hlav : (s.procs p').lastActiveViewNum = w := by
      have := pr.lav
      omega
    exact Nat.le_trans (hlog hlav) (pr.log (by omega)).length_le
  | commit v cn =>
    obtain ⟨w, hw, hch⟩ := hinv
    exact ⟨w, hw, hf.chosen hch⟩
  | startViewChange _ _ => trivial
  | doViewChange q v L cn lav =>
    obtain ⟨p', rfl, hlt, hview, hpre, hlead, ⟨L₀, hsl, hL₀⟩, hcn, ⟨w, hw, hch⟩, hhist,
      hleader, huniq⟩ := hinv
    have pr := hf.procs_progress p'
    have hlavs : Started s lav := startLog_started hsl
    refine ⟨p', rfl, hlt, Nat.le_trans hview pr.view, hpre.trans (hf.vl_grow lav hlavs), ?_,
      ⟨L₀, hf.startLog hsl, hL₀⟩, hcn, ⟨w, hw, hf.chosen hch⟩, ?_, ?_, ?_⟩
    · intro hmod
      rw [hlead hmod]
      apply Eq.symm
      apply Classical.byContradiction
      intro hne
      obtain ⟨hmodp, hle⟩ := hf.vl_change lav hne
      have hpp : p' = p := Fin.ext (by omega)
      subst hpp
      omega
    · intro w' k' hok hw'
      rcases hf.mem_cases hok with hok | hok
      · exact hhist w' k' hok hw'
      · obtain ⟨hq, hle⟩ := hf.new_ok _ _ _ hok
        have hpp : p' = p := Fin.ext hq
        subst hpp
        omega
    · intro w' hs' hmod hw'
      rcases hf.started_cases hs' with hs' | ⟨L', cn', hsv⟩
      · exact hleader w' hs' hmod hw'
      · obtain ⟨hmodp, hle, _, _⟩ := hf.new_sv _ _ _ hsv
        have hpp : p' = p := Fin.ext (by omega)
        subst hpp
        omega
    · intro L' cn' lav' hd
      rcases hf.mem_cases hd with hd | hd
      · exact huniq _ _ _ hd
      · obtain ⟨_, hno, _⟩ := hf.new_dvc _ _ _ _ _ hd
        exact absurd hm (hno _ _ _)
  | startView L v cn =>
    obtain ⟨hv, hpre, huniq, Q, hQ, hcard, d, lavd, hd, hmax⟩ := hinv
    have hs : Started s v := Or.inr ⟨L, cn, hm⟩
    refine ⟨hv, hpre.trans (hf.vl_grow v hs), ?_, Q,
      fun m hmQ => ⟨hf.mem (hQ m hmQ).1, (hQ m hmQ).2⟩, hcard, d, lavd, hd, hmax⟩
    intro L' cn' hsv
    rcases hf.mem_cases hsv with hsv | hsv
    · exact huniq _ _ hsv
    · exact absurd hs (hf.new_sv _ _ _ hsv).2.2.1
  | recovery _ _ => exact hinv.elim
  | recoveryResponseLeader _ _ _ _ _ _ => exact hinv.elim
  | recoveryResponse _ _ _ _ => exact hinv.elim

/-- The processes other than `p` still satisfy the invariant. -/
theorem Frame.procFacts_other (hf : Frame s s' VL VL' p new) (h : Inv s VL)
    {q : Fin c.numProcesses} (hq : q ≠ p) : ProcFacts s' VL' q := by
  have hp := h.procFacts q
  have heq := hf.other q hq
  have hqv : q.val ≠ p.val := fun e => hq (Fin.ext e)
  obtain ⟨L, hsl, hL⟩ := hp.start_log
  have hlavs : Started s (s.procs q).lastActiveViewNum := startLog_started hsl
  obtain ⟨w, hw, hch⟩ := hp.commit_chosen
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩ <;> rw [heq]
  · exact hp.not_recovering
  · exact hp.lav_le_view
  · exact hp.normal_iff
  · exact hp.log_prefix.trans (hf.vl_grow _ hlavs)
  · intro hmod
    rw [hp.leader_log hmod]
    apply Eq.symm
    apply Classical.byContradiction
    intro hne
    exact hqv (by rw [← hmod]; exact (hf.vl_change _ hne).1)
  · exact ⟨L, hf.startLog hsl, hL⟩
  · exact hp.commit_le
  · exact ⟨w, hw, hf.chosen hch⟩
  · intro hst L' cn' lav' hd
    rcases hf.mem_cases hd with hd | hd
    · exact hp.no_dvc hst _ _ _ hd
    · exact hqv (hf.new_dvc _ _ _ _ _ hd).1
  · intro w' hs' hmod
    rcases hf.started_cases hs' with hs' | ⟨L', cn', hsv⟩
    · exact hp.leader_started w' hs' hmod
    · exact absurd (hmod.symm.trans (hf.new_sv _ _ _ hsv).1) hqv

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
  exact ⟨fun q => (hfacts q).not_recovering, fun q => (hfacts q).lav_le_view,
    fun q => (hfacts q).normal_iff, fun q => (hfacts q).log_prefix,
    fun q => (hfacts q).leader_log, fun q => (hfacts q).start_log,
    fun q => (hfacts q).commit_le, fun q => (hfacts q).commit_chosen,
    fun q => (hfacts q).no_dvc, fun q => (hfacts q).leader_started, hnd,
    fun m hm => (hf.mem_cases hm).elim (hf.msgInv h) (hnew m)⟩

end frame

end VsrTla
