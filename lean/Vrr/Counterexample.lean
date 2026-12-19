module

/-
VR Revisited's recovery protocol (§8 of `SPECIFICATION.md`, VRR §4.3) can
lose a committed operation. A replica that crashes forgets the view-change
messages it sent, but those messages stay in the network and still count.

With three replicas R0, R1, R2 (`f = 1`), all starting normal in view 0
whose primary is R0:

1. R1 times out and sends START-VIEW-CHANGE for view 1, then crashes and
   recovers into view 0 from R0 and R2.
2. R2 times out, and with R1's old START-VIEW-CHANGE sends DO-VIEW-CHANGE
   for view 1 with its empty log. It crashes and recovers into view 0 from
   R0 and R1.
3. R0 prepares `true`, R2 acknowledges it, and R0 commits it.
4. R1 times out again, sends its own DO-VIEW-CHANGE for view 1, and as
   primary of view 1 starts it from that and R2's old DO-VIEW-CHANGE: two
   empty logs.
5. R1 prepares `false`, R2 moves to view 1 and acknowledges it, and R1
   commits it.

R0 has committed `[true]` and R1 `[false]`: S1 fails. Every step follows the
rules of the paper, and no more than `f` replicas are recovering at a time.
-/

public import Vrr.Model

@[expose] public section

namespace Vrr.Counterexample


abbrev C : Config := ⟨1⟩

def R0 : Replica C := ⟨0, by decide +kernel⟩
def R1 : Replica C := ⟨1, by decide +kernel⟩
def R2 : Replica C := ⟨2, by decide +kernel⟩

abbrev S := Sys C Bool

instance (s : S) (p : Replica C) : Decidable (isPrimary s p) :=
  inferInstanceAs (Decidable (primary C _ = p))

/-! ## What each action does, as a function of the state -/

def doSVC (s : S) (p : Replica C) (w : Nat) : S :=
  ⟨update s.procs p
    { s.procs p with
      viewNum := w
      status := .viewChange
      lastNormalView :=
        if (s.procs p).status = .normal then (s.procs p).viewNum else (s.procs p).lastNormalView
      dvcSent := false },
    s.msgs ++ [.startViewChange w p.val]⟩

def doCrash (s : S) (p : Replica C) : S :=
  ⟨update s.procs p
    { viewNum := 0, status := .recovering, log := [], commitNum := 0, lastNormalView := 0,
      dvcSent := false, nonce := (s.procs p).nonce + 1 },
    s.msgs ++ [.recovery p.val ((s.procs p).nonce + 1)]⟩

def doAnswerRecovery (s : S) (p : Replica C) (i x : Nat) : S :=
  ⟨s.procs, s.msgs ++
    [.recoveryResponse (s.procs p).viewNum x
      (if primary C (s.procs p).viewNum = p then some ((s.procs p).log, (s.procs p).commitNum)
        else none) p.val i]⟩

def doRecover (s : S) (p : Replica C) (v : Nat) (log : List Bool) (k : Nat) : S :=
  ⟨update s.procs p
    { s.procs p with
      viewNum := v
      status := .normal
      log := log
      commitNum := k
      lastNormalView := v },
    s.msgs⟩

def doDVC (s : S) (p : Replica C) : S :=
  ⟨update s.procs p { s.procs p with dvcSent := true },
    s.msgs ++ [.doViewChange (s.procs p).viewNum (s.procs p).log (s.procs p).lastNormalView
      (s.procs p).commitNum p.val]⟩

def doRequest (s : S) (p : Replica C) (cmd : Bool) : S :=
  ⟨update s.procs p { s.procs p with log := (s.procs p).log ++ [cmd] },
    s.msgs ++ [.prepare (s.procs p).viewNum cmd ((s.procs p).log.length + 1)
      (s.procs p).commitNum]⟩

def doAcceptPrepare (s : S) (p : Replica C) (cmd : Bool) (k : Nat) : S :=
  ⟨update s.procs p
    { s.procs p with
      log := (s.procs p).log ++ [cmd]
      commitNum := max (s.procs p).commitNum k },
    s.msgs ++ [.prepareOk (s.procs p).viewNum ((s.procs p).log.length + 1) p.val]⟩

def doCommit (s : S) (p : Replica C) (k : Nat) : S :=
  ⟨update s.procs p { s.procs p with commitNum := k }, s.msgs⟩

def doStartView (s : S) (p : Replica C) (Q : List (Msg Bool)) (log : List Bool) : S :=
  ⟨update s.procs p
    { s.procs p with
      status := .normal
      log := log
      commitNum := (Q.map dvcCommit).foldl max 0
      lastNormalView := (s.procs p).viewNum },
    s.msgs ++ [.startView (s.procs p).viewNum log ((Q.map dvcCommit).foldl max 0)]⟩

def doAcceptStartView (s : S) (p : Replica C) (w : Nat) (log : List Bool) (k : Nat) : S :=
  ⟨update s.procs p
    { s.procs p with
      log := log
      viewNum := w
      status := .normal
      lastNormalView := w
      commitNum := max (s.procs p).commitNum k },
    s.msgs ++ (if k < log.length then [.prepareOk w log.length p.val] else [])⟩

/-! ## The run -/

def s0 : S := ⟨fun _ => initProc, []⟩
def s1 : S := doSVC s0 R1 1
def s2 : S := doCrash s1 R1
def s3 : S := doAnswerRecovery s2 R0 1 1
def s4 : S := doAnswerRecovery s3 R2 1 1
def s5 : S := doRecover s4 R1 0 [] 0
def s6 : S := doSVC s5 R2 1
def s7 : S := doDVC s6 R2
def s8 : S := doCrash s7 R2
def s9 : S := doAnswerRecovery s8 R0 2 1
def s10 : S := doAnswerRecovery s9 R1 2 1
def s11 : S := doRecover s10 R2 0 [] 0
def s12 : S := doRequest s11 R0 true
def s13 : S := doAcceptPrepare s12 R2 true 0
def s14 : S := doCommit s13 R0 1
def s15 : S := doSVC s14 R1 1
def s16 : S := doDVC s15 R1
def Q : List (Msg Bool) := [.doViewChange 1 [] 0 0 1, .doViewChange 1 [] 0 0 2]
def s17 : S := doStartView s16 R1 Q []
def s18 : S := doRequest s17 R1 false
def s19 : S := doAcceptStartView s18 R2 1 [] 0
def s20 : S := doAcceptPrepare s19 R2 false 0
def s21 : S := doCommit s20 R1 1

/-! ## Each step is allowed -/

theorem next_timeout {s : S} {p : Replica C} (h : timeout p s (doSVC s p ((s.procs p).viewNum + 1))) :
    NextPaper s (doSVC s p ((s.procs p).viewNum + 1)) :=
  ⟨p, Or.inl (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl h))))))⟩

theorem next_crash {s : S} {p : Replica C} (h : crashDiskless p s (doCrash s p)) :
    NextPaper s (doCrash s p) :=
  ⟨p, Or.inr (Or.inr h)⟩

theorem next_step {s s' : S} (p : Replica C) (h : Step p s s') : NextPaper s s' := ⟨p, Or.inl h⟩

theorem next_recovery {s s' : S} (p : Replica C) (h : PaperRecovery p s s') : NextPaper s s' :=
  ⟨p, Or.inr (Or.inl h)⟩

theorem t1 : NextPaper s0 s1 :=
  next_timeout ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t2 : NextPaper s1 s2 := next_crash ⟨by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t3 : NextPaper s2 s3 := next_recovery R0 <|
  Or.inl ⟨by decide +kernel, 1, 1, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t4 : NextPaper s3 s4 := next_recovery R2 <|
  Or.inl ⟨by decide +kernel, 1, 1, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t5 : NextPaper s4 s5 := next_recovery R1 <|
  Or.inr ⟨by decide +kernel, by decide +kernel, [], 0, by decide +kernel, rfl, rfl⟩

theorem t6 : NextPaper s5 s6 :=
  next_timeout ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t7 : NextPaper s6 s7 := next_step R2 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inl ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t8 : NextPaper s7 s8 := next_crash ⟨by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t9 : NextPaper s8 s9 := next_recovery R0 <|
  Or.inl ⟨by decide +kernel, 2, 1, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t10 : NextPaper s9 s10 := next_recovery R1 <|
  Or.inl ⟨by decide +kernel, 2, 1, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t11 : NextPaper s10 s11 := next_recovery R2 <|
  Or.inr ⟨by decide +kernel, by decide +kernel, [], 0, by decide +kernel, rfl, rfl⟩

theorem t12 : NextPaper s11 s12 := next_step R0 <| Or.inl
  ⟨by decide +kernel, by decide +kernel, true, by decide +kernel, rfl, rfl⟩

theorem t13 : NextPaper s12 s13 := next_step R2 <| Or.inr <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, by decide +kernel, true, 1, 0, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t14 : NextPaper s13 s14 := next_step R0 <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, by decide +kernel, 1, by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t15 : NextPaper s14 s15 :=
  next_timeout ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t16 : NextPaper s15 s16 := next_step R1 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inl ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t17 : NextPaper s16 s17 := next_step R1 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, by decide +kernel, Q, by decide +kernel, by decide +kernel,
    by decide +kernel, by decide +kernel, [], 0, 0, 1, by decide +kernel, max_lnv, rfl, rfl⟩
where
  max_lnv : ∀ (log₂ : List Bool) (lnv₂ k₂ j₂ : Nat),
      Msg.doViewChange (s16.procs R1).viewNum log₂ lnv₂ k₂ j₂ ∈ Q →
        lnv₂ < 0 ∨ (lnv₂ = 0 ∧ log₂.length ≤ ([] : List Bool).length) := by
    intro L lnv k j hm
    simp only [Q, List.mem_cons, Msg.doViewChange.injEq, List.not_mem_nil, or_false] at hm
    rcases hm with ⟨_, rfl, rfl, _, _⟩ | ⟨_, rfl, rfl, _, _⟩ <;> simp

theorem t18 : NextPaper s17 s18 := next_step R1 <| Or.inl
  ⟨by decide +kernel, by decide +kernel, false, by decide +kernel, rfl, rfl⟩

theorem t19 : NextPaper s18 s19 := next_step R2 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, 1, [], 0, by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t20 : NextPaper s19 s20 := next_step R2 <| Or.inr <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, by decide +kernel, false, 1, 0, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t21 : NextPaper s20 s21 := next_step R1 <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, by decide +kernel, 1, by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem reachable_s21 : ReachablePaper s21 := by
  have h0 : ReachablePaper s0 := .init ⟨rfl, rfl⟩
  exact .step (.step (.step (.step (.step (.step (.step (.step (.step (.step (.step (.step
    (.step (.step (.step (.step (.step (.step (.step (.step (.step h0 t1) t2) t3) t4) t5) t6)
    t7) t8) t9) t10) t11) t12) t13) t14) t15) t16) t17) t18) t19) t20) t21

theorem committed_R0 : committed (s21.procs R0) = [true] := by decide +kernel
theorem committed_R1 : committed (s21.procs R1) = [false] := by decide +kernel

/-- VR Revisited as written, with crashes, violates S1 Agreement. -/
theorem recovery_breaks_agreement : ∃ s : Sys C Bool, ReachablePaper s ∧ ¬ Agreement s := by
  refine ⟨s21, reachable_s21, fun h => ?_⟩
  rcases h R0 R1 with h | h <;> rw [committed_R0, committed_R1] at h <;>
    exact absurd h (by decide +kernel)

end Vrr.Counterexample
