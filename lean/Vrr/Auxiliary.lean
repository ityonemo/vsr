module

/-
Facts about every reachable state that the temporal liveness proof needs on
top of the safety invariant:

* a replica in view-change has sent its START-VIEW-CHANGE, unless its view
  has started (it moved there on a message of the started view, §7);
* a normal primary has sent a PREPARE for every entry it added in its view
  (§5.2), and its commit-number covers its START-VIEW (§6.3);
* a normal backup has acknowledged its whole log (§5.3, §6.4, and the
  correction of §7), or the START-VIEW it installed had it all committed.
-/

public import Vrr.Liveness

@[expose] public section

set_option linter.unusedSectionVars false

namespace Vrr


variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-- The auxiliary facts about one replica. -/
structure AuxP (s : Sys c Cmd) (p : Replica c) : Prop where
  own_svc : (s.procs p).status = .viewChange →
    Msg.startViewChange (s.procs p).viewNum p.val ∈ s.msgs ∨ Started s (s.procs p).viewNum
  prepared : (s.procs p).status = .normal → primary c (s.procs p).viewNum = p →
    ∀ L₀, StartLog s (s.procs p).viewNum L₀ → ∀ i cmd, L₀.length ≤ i →
      (s.procs p).log[i]? = some cmd →
        ∃ k, Msg.prepare (s.procs p).viewNum cmd (i + 1) k ∈ s.msgs
  leader_commit : (s.procs p).status = .normal → primary c (s.procs p).viewNum = p →
    ∀ L k, Msg.startView (s.procs p).viewNum L k ∈ s.msgs → k ≤ (s.procs p).commitNum
  acked : (s.procs p).status = .normal → primary c (s.procs p).viewNum ≠ p →
    (s.procs p).log = [] ∨
      Msg.prepareOk (s.procs p).viewNum (s.procs p).log.length p.val ∈ s.msgs ∨
      ∃ k ≥ (s.procs p).log.length,
        Msg.startView (s.procs p).viewNum (s.procs p).log k ∈ s.msgs

section basics

variable {s s' : Sys c Cmd}

theorem started_mono (hm : ∀ m ∈ s.msgs, m ∈ s'.msgs) {v : Nat} (h : Started s v) :
    Started s' v := by
  rcases h with h | ⟨L, k, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨L, k, hm _ h⟩

theorem startLog_mono (hm : ∀ m ∈ s.msgs, m ∈ s'.msgs) {v : Nat} {L : List Cmd}
    (h : StartLog s v L) : StartLog s' v L := by
  rcases h with h | ⟨k, h⟩
  · exact Or.inl h
  · exact Or.inr ⟨k, hm _ h⟩

theorem mem_of_append {new : List (Msg Cmd)} (hms : s'.msgs = s.msgs ++ new) :
    ∀ m ∈ s.msgs, m ∈ s'.msgs := by
  intro m hm
  rw [hms]
  exact List.mem_append_left _ hm

theorem mem_new_of_append {new : List (Msg Cmd)} (hms : s'.msgs = s.msgs ++ new) {m : Msg Cmd}
    (hm : m ∈ new) : m ∈ s'.msgs := by
  rw [hms]
  exact List.mem_append_right _ hm

/-- A start log after a step is an old one or comes from a new START-VIEW. -/
theorem startLog_cases {new : List (Msg Cmd)} (hms : s'.msgs = s.msgs ++ new) {v : Nat}
    {L : List Cmd} (h : StartLog s' v L) :
    StartLog s v L ∨ ∃ k, Msg.startView v L k ∈ new := by
  rcases h with h | ⟨k, h⟩
  · exact Or.inl (Or.inl h)
  · rw [hms] at h
    rcases List.mem_append.mp h with h | h
    · exact Or.inl (Or.inr ⟨k, h⟩)
    · exact Or.inr ⟨k, h⟩

/--
The facts carry over when the replica's view, status and log stay, its
commit-number does not drop, and no new START-VIEW is for a view it leads.
-/
theorem AuxP.mono {p : Replica c} (h : AuxP s p) {new : List (Msg Cmd)}
    (hv : (s'.procs p).viewNum = (s.procs p).viewNum)
    (hst : (s'.procs p).status = (s.procs p).status)
    (hl : (s'.procs p).log = (s.procs p).log)
    (hc : (s.procs p).commitNum ≤ (s'.procs p).commitNum)
    (hms : s'.msgs = s.msgs ++ new)
    (hsv : ∀ w L k, Msg.startView w L k ∈ new → primary c w ≠ p) : AuxP s' p := by
  have hm := mem_of_append hms
  refine ⟨?_, ?_, ?_, ?_⟩
  · rw [hst, hv]
    intro e
    rcases h.own_svc e with h | h
    · exact Or.inl (hm _ h)
    · exact Or.inr (started_mono hm h)
  · rw [hst, hv, hl]
    intro hn hpp L₀ hsl i cmd hi hget
    rcases startLog_cases hms hsl with hsl | ⟨k, hnew⟩
    · obtain ⟨k, hk⟩ := h.prepared hn hpp L₀ hsl i cmd hi hget
      exact ⟨k, hm _ hk⟩
    · exact absurd hpp (hsv _ _ _ hnew)
  · rw [hst, hv]
    intro hn hpp L k hsvm
    rw [hms] at hsvm
    rcases List.mem_append.mp hsvm with hold | hnew
    · exact Nat.le_trans (h.leader_commit hn hpp L k hold) hc
    · exact absurd hpp (hsv _ _ _ hnew)
  · rw [hst, hv, hl]
    intro hn hpp
    rcases h.acked hn hpp with h | h | ⟨k, hk, h⟩
    · exact Or.inl h
    · exact Or.inr (Or.inl (hm _ h))
    · exact Or.inr (Or.inr ⟨k, hk, hm _ h⟩)

/-- A message of the normal case is for a started view. -/
theorem started_of_normalMsg {VL : Nat → List Cmd} (h : Inv s VL) {m : Msg Cmd}
    (hm : m ∈ s.msgs) {w : Nat} (hw : normalMsgView m = some w) : Started s w := by
  cases m with
  | prepare v cmd n k =>
    simp only [normalMsgView, Option.some.injEq] at hw
    subst hw
    exact (h.msg_inv _ hm).1
  | prepareOk v n q =>
    simp only [normalMsgView, Option.some.injEq] at hw
    subst hw
    obtain ⟨_, _, hs, _⟩ := h.msg_inv _ hm
    exact hs
  | commit v k =>
    simp only [normalMsgView, Option.some.injEq] at hw
    subst hw
    exact (h.msg_inv _ hm).1
  | _ => simp [normalMsgView] at hw

/-- A normal replica's view has started. -/
theorem started_of_normal {VL : Nat → List Cmd} (h : Inv s VL) {q : Replica c}
    (hn : (s.procs q).status = .normal) : Started s (s.procs q).viewNum := by
  obtain ⟨L, hsl, _⟩ := h.start_log q
  rw [← (h.normal_iff q).mp hn]
  exact startLog_started hsl

/-- A primary whose view has started is normal in it. -/
theorem normal_of_started {VL : Nat → List Cmd} (h : Inv s VL) {q : Replica c}
    (hpq : primary c (s.procs q).viewNum = q) (hs : Started s (s.procs q).viewNum) :
    (s.procs q).status = .normal := by
  have h1 := h.leader_started q _ hs hpq
  have h2 := h.lnv_le_view q
  exact (h.normal_iff q).mpr (by omega)

/-- The start logs of a view agree. -/
theorem startLog_unique {VL : Nat → List Cmd} (h : Inv s VL) {v : Nat} {L L' : List Cmd}
    (h₁ : StartLog s v L) (h₂ : StartLog s v L') : L = L' := by
  rcases h₁ with ⟨rfl, rfl⟩ | ⟨k, h₁⟩ <;> rcases h₂ with ⟨hv, rfl⟩ | ⟨k', h₂⟩
  · rfl
  · exact absurd (h.msg_inv _ h₂).1 (by omega)
  · exact absurd (h.msg_inv _ h₁).1 (by omega)
  · obtain ⟨_, _, huniq, _⟩ := h.msg_inv _ h₁
    exact (huniq _ _ h₂).1.symm

theorem getElem?_concat_cases {α : Type} {l : List α} {x y : α} {i : Nat}
    (h : (l ++ [x])[i]? = some y) : l[i]? = some y ∨ (i = l.length ∧ y = x) := by
  rcases Nat.lt_or_ge i l.length with hi | hi
  · rw [List.getElem?_append_left hi] at h
    exact Or.inl h
  · rw [List.getElem?_append_right hi] at h
    rcases Nat.lt_or_ge (i - l.length) 1 with hj | hj
    · have : i - l.length = 0 := by omega
      rw [this] at h
      simp at h
      exact Or.inr ⟨by omega, h.symm⟩
    · rw [List.getElem?_eq_none (by simp; omega)] at h
      cases h

theorem Step.ofRequestState {p : Replica c} (h : requestState p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofAnswerGetState {p : Replica c} (h : answerGetState p s s') : Step p s s' := by
  simp only [Step, h, true_or, or_true]
theorem Step.ofAcceptNewState {p : Replica c} (h : acceptNewState p s s') : Step p s s' := by
  simp only [Step, h, or_true]

end basics

/-! ## Each step keeps the facts -/

section steps

variable {s s' : Sys c Cmd} {p : Replica c}

/-- The replicas that do not act. -/
theorem aux_other (hr : Reachable s) (hstep : Step p s s') {q : Replica c} (hq : q ≠ p)
    (ha : AuxP s q) : AuxP s' q := by
  obtain ⟨VL, h⟩ := reachable_inv hr
  obtain ⟨VL', new, hf, _⟩ := inv_step h hstep
  have he := hf.other q hq
  refine ha.mono (by rw [he]) (by rw [he]) (by rw [he]) (by rw [he]; exact Nat.le_refl _)
    hf.msgs ?_
  intro w L k hn e
  exact hq (e.symm.trans (hf.new_sv _ _ _ hn).1)

/-- Steps that keep the replica's view, status and log, and start no view. -/
theorem aux_same (ha : AuxP s p) {new : List (Msg Cmd)}
    (hps : s'.procs p = s.procs p ∨
      ∃ ps', s'.procs p = ps' ∧ ps'.viewNum = (s.procs p).viewNum ∧
        ps'.status = (s.procs p).status ∧ ps'.log = (s.procs p).log ∧
        (s.procs p).commitNum ≤ ps'.commitNum)
    (hms : s'.msgs = s.msgs ++ new) (hsv : ∀ w L k, Msg.startView w L k ∉ new) :
    AuxP s' p := by
  rcases hps with hps | ⟨ps', hps, hv, hst, hl, hc⟩
  · exact ha.mono (by rw [hps]) (by rw [hps]) (by rw [hps]) (by rw [hps]; exact Nat.le_refl _)
      hms (fun w L k hn => absurd hn (hsv w L k))
  · exact ha.mono (by rw [hps, hv]) (by rw [hps, hst]) (by rw [hps, hl]) (by rw [hps]; exact hc)
      hms (fun w L k hn => absurd hn (hsv w L k))

theorem aux_clientRequest (ha : AuxP s p) (hstep : clientRequest p s s') : AuxP s' p := by
  obtain ⟨hn, hprim, cmd, _, hps, hms⟩ := hstep
  obtain ⟨hself, _⟩ := procs_of_update hps
  have hm := mem_of_append hms
  have hpp : primary c (s.procs p).viewNum = p := hprim
  refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
  · intro e
    rw [hn] at e
    cases e
  · intro _ _ L₀ hsl i cmd' hi hget
    rcases startLog_cases hms hsl with hsl | ⟨k, hnew⟩
    · rcases getElem?_concat_cases hget with hget | ⟨rfl, rfl⟩
      · obtain ⟨k, hk⟩ := ha.prepared hn hpp L₀ hsl i cmd' hi hget
        exact ⟨k, hm _ hk⟩
      · exact ⟨_, mem_new_of_append hms (List.mem_singleton_self _)⟩
    · simp at hnew
  · intro _ _ L k hsvm
    rw [hms] at hsvm
    rcases List.mem_append.mp hsvm with hold | hnew
    · exact ha.leader_commit hn hpp L k hold
    · simp at hnew
  · intro _ hne
    exact absurd hpp hne

theorem aux_acceptPrepare (hstep : acceptPrepare p s s') : AuxP s' p := by
  obtain ⟨hn, hnp, cmd, n, k, _, hneq, hps, hms⟩ := hstep
  obtain ⟨hself, _⟩ := procs_of_update hps
  have hpp : primary c (s.procs p).viewNum ≠ p := hnp
  refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
  · intro e
    rw [hn] at e
    cases e
  · intro _ e
    exact absurd e hpp
  · intro _ e
    exact absurd e hpp
  · intro _ _
    refine Or.inr (Or.inl ?_)
    rw [List.length_append, List.length_singleton, ← hneq]
    exact mem_new_of_append hms (List.mem_singleton_self _)

theorem aux_startViewChange {w : Nat} (hstep : startViewChange p s s' w) : AuxP s' p := by
  obtain ⟨_, _, hps, hms⟩ := hstep
  obtain ⟨hself, _⟩ := procs_of_update hps
  refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
  · intro _
    exact Or.inl (mem_new_of_append hms (List.mem_singleton_self _))
  all_goals intro e; cases e

theorem aux_laterView (hr : Reachable s) (hstep : laterView p s s') : AuxP s' p := by
  obtain ⟨VL, h⟩ := reachable_inv hr
  obtain ⟨_, m, w, hm, hnv, _, hps, hms⟩ := hstep
  obtain ⟨hself, _⟩ := procs_of_update hps
  refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
  · intro _
    exact Or.inr (started_mono (mem_of_append hms) (started_of_normalMsg h hm hnv))
  all_goals intro e; cases e

theorem aux_startView (hr : Reachable s) (hstep : startView p s s') : AuxP s' p := by
  have hr' : Reachable s' := .step hr ⟨p, Or.inl (Step.ofStartView hstep)⟩
  obtain ⟨VL', h'⟩ := reachable_inv hr'
  obtain ⟨_, hpw, Q, _, _, _, _, log, lnv, k, j, _, _, hps, hms⟩ := hstep
  obtain ⟨hself, _⟩ := procs_of_update hps
  have hnew : Msg.startView (s.procs p).viewNum log ((Q.map dvcCommit).foldl max 0) ∈ s'.msgs :=
    mem_new_of_append hms (List.mem_singleton_self _)
  refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
  · intro e
    cases e
  · intro _ _ L₀ hsl i cmd hi hget
    have := startLog_unique h' hsl (Or.inr ⟨_, hnew⟩)
    subst this
    rw [List.getElem?_eq_none hi] at hget
    cases hget
  · intro _ _ L k' hsvm
    obtain ⟨_, _, huniq, _⟩ := h'.msg_inv _ hnew
    rw [(huniq _ _ hsvm).2]
    exact Nat.le_refl _
  · intro _ e
    exact absurd hpw e

theorem aux_acceptStartView (hstep : acceptStartView p s s') : AuxP s' p := by
  obtain ⟨_, w, log, k, hsvm, hpw, _, hps, hms⟩ := hstep
  obtain ⟨hself, _⟩ := procs_of_update hps
  refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
  · intro e
    cases e
  · intro _ e
    exact absurd e hpw
  · intro _ e
    exact absurd e hpw
  · intro _ _
    by_cases hk : k < log.length
    · simp only [hk, ↓reduceIte] at hms
      exact Or.inr (Or.inl (mem_new_of_append hms (List.mem_singleton_self _)))
    · simp only [hk, ↓reduceIte] at hms
      exact Or.inr (Or.inr ⟨k, by omega, mem_of_append hms _ hsvm⟩)

theorem aux_acceptNewState (hr : Reachable s) (ha : AuxP s p) (hstep : acceptNewState p s s') :
    AuxP s' p := by
  obtain ⟨VL, h⟩ := reachable_inv hr
  obtain ⟨l, n, k, hmem, hln, hcase, hms⟩ := hstep
  obtain ⟨hs, R, hR, hRn, _, _, _, _, _⟩ := h.msg_inv _ hmem
  have hok : Msg.prepareOk (s.procs p).viewNum n p.val ∈ s'.msgs :=
    mem_new_of_append hms (List.mem_singleton_self _)
  rcases hcase with ⟨hn, hlen, hps⟩ | ⟨hvc, hlen, hps⟩
  · obtain ⟨hself, _⟩ := procs_of_update hps
    by_cases hpp : primary c (s.procs p).viewNum = p
    · -- A primary's log is its view's whole log, so the suffix is empty.
      have hlnv := (h.normal_iff p).mp hn
      have hlog := h.leader_log p (by rw [hlnv]; exact hpp)
      rw [hlnv] at hlog
      have := hR.length_le
      rw [← hlog] at this
      have hl0 : l = [] := List.eq_nil_of_length_eq_zero (by omega)
      subst hl0
      refine aux_same ha (Or.inr ⟨_, hself, rfl, rfl, List.append_nil _, Nat.le_max_left _ _⟩)
        hms (by simp)
    · refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
      · intro e
        rw [hn] at e
        cases e
      · intro _ e
        exact absurd e hpp
      · intro _ e
        exact absurd e hpp
      · intro _ _
        refine Or.inr (Or.inl ?_)
        rw [List.length_append]
        have : (s.procs p).log.length + l.length = n := by omega
        rw [this]
        exact hok
  · obtain ⟨hself, _⟩ := procs_of_update hps
    have hcl := h.commit_le p
    by_cases hpp : primary c (s.procs p).viewNum = p
    · have := normal_of_started h hpp hs
      rw [hvc] at this
      cases this
    · refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hself] <;> dsimp only
      · intro e
        cases e
      · intro _ e
        exact absurd e hpp
      · intro _ e
        exact absurd e hpp
      · intro _ _
        refine Or.inr (Or.inl ?_)
        rw [List.length_append, List.length_take, Nat.min_eq_left hcl]
        have : (s.procs p).commitNum + l.length = n := by omega
        rw [this]
        exact hok

/-- Every step keeps the facts of every replica. -/
theorem aux_step (hr : Reachable s) (ha : ∀ q, AuxP s q) (hstep : Step p s s') :
    ∀ q, AuxP s' q := by
  intro q
  by_cases hq : q = p
  · subst hq
    have hp := ha q
    rcases hstep with hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs | hs
    · exact aux_clientRequest hp hs
    · obtain ⟨_, _, hps, hms⟩ := hs
      exact aux_same hp (Or.inl (congrFun hps q)) hms (by simp)
    · obtain ⟨_, _, k, hlt, _, _, hps, hms⟩ := hs
      obtain ⟨hself, _⟩ := procs_of_update hps
      exact aux_same hp (Or.inr ⟨_, hself, rfl, rfl, rfl, Nat.le_of_lt hlt⟩)
        (by rw [hms, List.append_nil]) (by simp)
    · exact aux_acceptPrepare hs
    · obtain ⟨_, _, k, _, hlt, _, hps, hms⟩ := hs
      obtain ⟨hself, _⟩ := procs_of_update hps
      exact aux_same hp (Or.inr ⟨_, hself, rfl, rfl, rfl, Nat.le_of_lt hlt⟩)
        (by rw [hms, List.append_nil]) (by simp)
    · exact aux_startViewChange hs.2
    · obtain ⟨w, _, hs⟩ := hs
      exact aux_startViewChange hs
    · obtain ⟨_, _, _, hps, hms⟩ := hs
      obtain ⟨hself, _⟩ := procs_of_update hps
      exact aux_same hp (Or.inr ⟨_, hself, rfl, rfl, rfl, Nat.le_refl _⟩) hms (by simp)
    · exact aux_startView hr hs
    · exact aux_acceptStartView hs
    · exact aux_laterView hr hs
    · obtain ⟨_, hps, hms⟩ := hs
      exact aux_same hp (Or.inl (congrFun hps q)) hms (by simp)
    · obtain ⟨_, _, _, _, _, _, hps, hms⟩ := hs
      exact aux_same hp (Or.inl (congrFun hps q)) hms (by simp)
    · exact aux_acceptNewState hr hp hs
  · exact aux_other hr hstep hq (ha q)

/-- The facts hold in every reachable state. -/
theorem aux_reachable {s : Sys c Cmd} (hr : Reachable s) : ∀ q, AuxP s q := by
  induction hr with
  | init hi =>
    obtain ⟨hm, hp⟩ := hi
    intro q
    refine ⟨?_, ?_, ?_, ?_⟩ <;> rw [hp] <;> simp only [initProc]
    · intro e
      cases e
    · intro _ _ L₀ _ i cmd _ hget
      simp at hget
    · intro _ _ L k hsv
      rw [hm] at hsv
      cases hsv
    · intro _ _
      simp
  | step hr hnext ih =>
    obtain ⟨p, hstep | ⟨_, hps, hms⟩⟩ := hnext
    · exact aux_step hr ih hstep
    · intro q
      exact (ih q).mono (by rw [hps]) (by rw [hps]) (by rw [hps]) (by rw [hps]; exact Nat.le_refl _)
        (by rw [hms, List.append_nil]) (fun _ _ _ h => by cases h)

end steps

end Vrr
