/-
The bounds of `TypeOK`: view numbers stay within `maxViewNum` and nonces
within `maxFailures`. They follow from the guards of the actions alone,
not from how the protocol reaches agreement.
-/

import VsrTla.ViewStampedReplication

set_option linter.unusedSectionVars false

namespace VsrTla

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-- The bounds on one process. -/
def ProcOk (c : Config) (ps : ProcState Cmd) : Prop :=
  ps.viewNum ≤ c.maxViewNum ∧ ps.lastActiveViewNum ≤ c.maxViewNum ∧
    ps.nonce ≤ c.maxFailures ∧ (ps.status = .recovering → ps.nonce < c.maxFailures)

/-- The bounds on the view numbers a message carries. -/
def MsgOk (c : Config) : Msg Cmd → Prop
  | .prepare _ v _ _ => v ≤ c.maxViewNum
  | .prepareOk _ v _ => v ≤ c.maxViewNum
  | .commit v _ => v ≤ c.maxViewNum
  | .startViewChange _ v => v ≤ c.maxViewNum
  | .doViewChange _ v _ _ lastActive => v ≤ c.maxViewNum ∧ lastActive ≤ c.maxViewNum
  | .startView _ v _ => v ≤ c.maxViewNum
  | .recovery _ _ => True
  | .recoveryResponseLeader _ _ v _ _ _ => v ≤ c.maxViewNum
  | .recoveryResponse _ _ v _ => v ≤ c.maxViewNum

/-- The inductive invariant: every process and every message within bounds. -/
def BoundsInv (s : Sys c Cmd) : Prop :=
  (∀ p, ProcOk c (s.procs p)) ∧ ∀ m ∈ s.msgs, MsgOk c m

/-! ## List helpers -/

theorem le_sum_of_mem {l : List Nat} {x : Nat} (h : x ∈ l) : x ≤ l.sum := by
  induction l with
  | nil => cases h
  | cons y ys ih =>
    simp only [List.sum_cons]
    cases h with
    | head => omega
    | tail _ h => have := ih h; omega

theorem foldl_max_le {l : List Nat} {a b : Nat} (hl : ∀ x ∈ l, x ≤ b) (ha : a ≤ b) :
    l.foldl max a ≤ b := by
  induction l generalizing a with
  | nil => exact ha
  | cons y ys ih =>
    simp only [List.foldl_cons]
    exact ih (fun x hx => hl x (List.mem_cons_of_mem _ hx))
      (Nat.max_le.mpr ⟨ha, hl y (List.mem_cons_self ..)⟩)

/-! ## Building the next state -/

theorem procOk_update {f : Fin c.numProcesses → ProcState Cmd} {p : Fin c.numProcesses}
    {ps : ProcState Cmd} (hf : ∀ q, ProcOk c (f q)) (hps : ProcOk c ps) :
    ∀ q, ProcOk c (update f p ps q) := by
  intro q
  unfold update
  split
  · exact hps
  · exact hf q

theorem msgOk_append {l new : List (Msg Cmd)} (hl : ∀ m ∈ l, MsgOk c m)
    (hnew : ∀ m ∈ new, MsgOk c m) : ∀ m ∈ l ++ new, MsgOk c m := by
  intro m hm
  rcases List.mem_append.mp hm with h | h
  · exact hl m h
  · exact hnew m h

/-- A step that replaces one process by `ps` and sends `new`. -/
theorem bounds_of_update {s s' : Sys c Cmd} {p : Fin c.numProcesses} {ps : ProcState Cmd}
    {new : List (Msg Cmd)} (h : BoundsInv s) (hp : s'.procs = update s.procs p ps)
    (hm : s'.msgs = s.msgs ++ new) (hps : ProcOk c ps) (hnew : ∀ m ∈ new, MsgOk c m) :
    BoundsInv s' := by
  refine ⟨?_, ?_⟩
  · rw [hp]; exact procOk_update h.1 hps
  · rw [hm]; exact msgOk_append h.2 hnew

/-- A step that leaves the processes as they are and sends `new`. -/
theorem bounds_of_send {s s' : Sys c Cmd} {new : List (Msg Cmd)} (h : BoundsInv s)
    (hp : s'.procs = s.procs) (hm : s'.msgs = s.msgs ++ new) (hnew : ∀ m ∈ new, MsgOk c m) :
    BoundsInv s' := by
  refine ⟨?_, ?_⟩
  · rw [hp]; exact h.1
  · rw [hm]; exact msgOk_append h.2 hnew

theorem single {m : Msg Cmd} (hm : MsgOk c m) : ∀ x ∈ [m], MsgOk c x := by
  intro x hx
  rw [List.mem_singleton.mp hx]
  exact hm

/-! ## Each action preserves the bounds -/

section actions

variable {s s' : Sys c Cmd} {p : Fin c.numProcesses}

theorem normalCaseOperation_bounds (h : BoundsInv s) (hstep : normalCaseOperation p s s') :
    BoundsInv s' := by
  have hp := h.1 p
  obtain ⟨hv, hlav, hn, hrec⟩ := hp
  rcases hstep with ⟨_, hstep⟩ | ⟨_, hstep⟩ | ⟨_, hstep⟩ | ⟨_, hstep | hstep⟩ | hstep
  · obtain ⟨cmd, _, hps, hms⟩ := hstep
    exact bounds_of_update h hps hms ⟨hv, hlav, hn, hrec⟩ (single hv)
  · obtain ⟨_, hms, hps⟩ := hstep
    exact bounds_of_send h hps hms (single hv)
  · obtain ⟨logNum, _, _, _, hps, hms⟩ := hstep
    exact bounds_of_update h hps (by rw [hms, List.append_nil]) ⟨hv, hlav, hn, hrec⟩
      (by intro m hm; cases hm)
  · obtain ⟨cmd, viewNum, commitNum, logNum, _, _, _, hps, hms⟩ := hstep
    exact bounds_of_update h hps hms ⟨hv, hlav, hn, hrec⟩ (single hv)
  · obtain ⟨viewNum, commitNum, _, _, _, _, hps, hms⟩ := hstep
    exact bounds_of_update h hps (by rw [hms, List.append_nil]) ⟨hv, hlav, hn, hrec⟩
      (by intro m hm; cases hm)
  · obtain ⟨sender, nonce, _, hps, ⟨_, _, hms⟩ | ⟨_, _, hms⟩⟩ := hstep
    · exact bounds_of_send h hps hms (single (c := c) hv)
    · exact bounds_of_send h hps hms (single (c := c) hv)

theorem sendStartViewChange_bounds {newViewNum : Nat} (h : BoundsInv s)
    (hle : newViewNum ≤ c.maxViewNum) (hstep : sendStartViewChange p newViewNum s s') :
    BoundsInv s' := by
  obtain ⟨hv, hlav, hn, _⟩ := h.1 p
  obtain ⟨_, hps, hms⟩ := hstep
  exact bounds_of_update h hps hms ⟨hle, hlav, hn, fun h => by cases h⟩ (single hle)

theorem viewChangeTransitions_bounds (h : BoundsInv s) (hstep : viewChangeTransitions p s s') :
    BoundsInv s' := by
  obtain ⟨hv, hlav, hn, _⟩ := h.1 p
  rcases hstep with ⟨_, _, hle, hstep⟩ | ⟨_, _, hms, hps⟩ | ⟨sender, v, hmem, _, hstep⟩ |
      ⟨log, v, commitNum, hmem, _, hps, hms⟩
  · exact sendStartViewChange_bounds h hle hstep
  · exact bounds_of_update h hps hms ⟨hv, hlav, hn, fun h => by cases h⟩
      (single (c := c) (m := doViewChangeOf p (s.procs p)) ⟨hv, hlav⟩)
  · exact sendStartViewChange_bounds h (h.2 _ hmem) hstep
  · have hle : v ≤ c.maxViewNum := h.2 _ hmem
    refine bounds_of_update h hps hms ⟨hle, hle, hn, fun h => by cases h⟩ ?_
    intro m hm
    obtain ⟨i, _, rfl⟩ := List.mem_map.mp hm
    exact hle

theorem recvMajorityDoViewChange_bounds {v : Nat} (h : BoundsInv s) (hle : v ≤ c.maxViewNum)
    (hstep : recvMajorityDoViewChange p v s s') : BoundsInv s' := by
  obtain ⟨_, _, hn, _⟩ := h.1 p
  obtain ⟨_, sender, log, commitNum, lastActive, _, _, hps, hms⟩ := hstep
  exact bounds_of_update h hps hms ⟨hle, hle, hn, fun h => by cases h⟩ (single hle)

theorem nonce_le_failures (s : Sys c Cmd) (p : Fin c.numProcesses) :
    (s.procs p).nonce ≤ failuresTriggeredTillNow s := by
  unfold failuresTriggeredTillNow
  have hmem : (s.procs p).nonce ∈ ((pids c).map (fun q => (s.procs q).nonce)).eraseDups :=
    List.mem_eraseDups.mpr (List.mem_map.mpr ⟨p, List.mem_finRange p, rfl⟩)
  have := le_sum_of_mem hmem
  omega

theorem failNode_bounds (h : BoundsInv s) (hstep : failNode p s s') : BoundsInv s' := by
  obtain ⟨_, _, hn, _⟩ := h.1 p
  obtain ⟨hfail, hps, hms⟩ := hstep
  have hlt : (s.procs p).nonce < c.maxFailures :=
    Nat.lt_of_le_of_lt (nonce_le_failures s p) hfail
  exact bounds_of_update h hps hms
    ⟨Nat.zero_le _, Nat.zero_le _, hn, fun _ => hlt⟩ (single (c := c) trivial)

theorem recoveryResponse_view_le (h : BoundsInv s) (nonce : Nat) :
    ∀ x ∈ (s.msgs.filterMap (recoveryResponseFor p nonce)).map Prod.snd, x ≤ c.maxViewNum := by
  intro x hx
  obtain ⟨⟨f, v⟩, hmem, rfl⟩ := List.mem_map.mp hx
  obtain ⟨m, hm, hf⟩ := List.mem_filterMap.mp hmem
  have hok := h.2 m hm
  cases m with
  | recoveryResponseLeader f' t v' cn log n =>
    simp only [recoveryResponseFor] at hf
    split at hf
    · cases hf; exact hok
    · cases hf
  | recoveryResponse f' t v' n =>
    simp only [recoveryResponseFor] at hf
    split at hf
    · cases hf; exact hok
    · cases hf
  | _ => simp [recoveryResponseFor] at hf

theorem recover_bounds (h : BoundsInv s) (hrec : (s.procs p).status = .recovering)
    (hstep : recover p s s') : BoundsInv s' := by
  obtain ⟨_, _, _, hlt⟩ := h.1 p
  obtain ⟨_, commitNum, log, _, hps, hms⟩ := hstep
  have hmax := foldl_max_le (recoveryResponse_view_le (p := p) h (s.procs p).nonce) (Nat.zero_le _)
  exact bounds_of_update h hps (by rw [hms, List.append_nil])
    ⟨hmax, hmax, hlt hrec, fun h => by cases h⟩ (by intro m hm; cases hm)

end actions

theorem vrNext_bounds {s s' : Sys c Cmd} (h : BoundsInv s) (hstep : VRNext s s') :
    BoundsInv s' := by
  rcases hstep with ⟨p, _, hstep⟩ | ⟨p, _, hstep⟩ | ⟨p, _, v, hle, _, _, hstep⟩ |
      ⟨_, p, _, hstep⟩ | ⟨p, hrec, hstep⟩
  · exact normalCaseOperation_bounds h hstep
  · exact viewChangeTransitions_bounds h hstep
  · exact recvMajorityDoViewChange_bounds h hle hstep
  · exact failNode_bounds h hstep
  · exact recover_bounds h hrec hstep

theorem init_bounds {s : State c Cmd} (h : Init s) : BoundsInv s.toSys := by
  obtain ⟨hm, hp, _⟩ := h
  refine ⟨?_, ?_⟩
  · intro q
    show ProcOk c (s.procs q)
    rw [hp]
    exact ⟨Nat.zero_le _, Nat.zero_le _, Nat.zero_le _, fun h => by cases h⟩
  · intro m hmem
    have : m ∈ s.msgs := hmem
    rw [hm] at this
    cases this

theorem reachable_bounds {s : State c Cmd} (h : Reachable s) : BoundsInv s.toSys := by
  induction h with
  | init h => exact init_bounds h
  | step _ hstep ih => exact vrNext_bounds ih hstep.1

/-- The parts of `TypeOK` that are bounds, in every reachable state. -/
theorem reachable_typeOK_bounds {s : State c Cmd} (h : Reachable s) (p : Fin c.numProcesses) :
    (s.procs p).viewNum ≤ c.maxViewNum ∧ (s.procs p).lastActiveViewNum ≤ c.maxViewNum ∧
      (s.procs p).nonce ≤ c.maxFailures := by
  obtain ⟨hv, hlav, hn, _⟩ := (reachable_bounds h).1 p
  exact ⟨hv, hlav, hn⟩

end VsrTla
