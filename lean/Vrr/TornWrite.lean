module

/-
§8 (correction) needs a replica's write to disk to be atomic: its log and
the rest of its state together. If a crash can fall between the two, S4 One
history per view fails.

With three replicas R0, R1, R2 (`f = 1`), all starting normal in view 0
whose primary is R0:

1. R0 prepares `true` as op 1 of view 0.
2. R1 times out and starts a view change to view 1; R2 follows it.
3. R2 and R1 send DO-VIEW-CHANGE, both with empty logs, and R1, the primary
   of view 1, starts it with an empty log.
4. R0 installs the START-VIEW: it writes the empty log, then crashes before
   it writes its view. It restarts as the normal primary of view 0, with an
   empty log.
5. R0 prepares `false` as op 1 of view 0.

The network now holds two PREPAREs for op 1 of view 0, with different
requests. The model's safety argument (`Vrr/Invariant.lean`) rests on there
being one: the replicas that acknowledged one of them count toward
committing the other.
-/

public import Vrr.Counterexample

@[expose] public section

namespace Vrr.TornWrite

open Vrr.Counterexample

/-- R0 installs the START-VIEW for view 1 from R1. -/
def installed (s : S) : S := doAcceptStartView s R0 1 [] 0

/-- R0's write tears: it keeps the log the START-VIEW gave it, and nothing else. -/
def doTorn (s : S) : S :=
  ⟨update s.procs R0 { s.procs R0 with log := ((installed s).procs R0).log }, s.msgs⟩

def s0 : S := ⟨fun _ => initProc, []⟩
def s1 : S := doRequest s0 R0 true
def s2 : S := doSVC s1 R1 1
def s3 : S := doSVC s2 R2 1
def s4 : S := doDVC s3 R2
def s5 : S := doDVC s4 R1
def Q : List (Msg Bool) := [.doViewChange 1 [] 0 0 2, .doViewChange 1 [] 0 0 1]
def s6 : S := doStartView s5 R1 Q []
def s7 : S := doTorn s6
def s8 : S := doRequest s7 R0 false

theorem next_step {s s' : S} (p : Replica C) (h : Step p s s') : NextTorn s s' := ⟨p, Or.inl h⟩

theorem t1 : NextTorn s0 s1 := next_step R0 <| Or.inl
  ⟨by decide +kernel, by decide +kernel, true, by decide +kernel, rfl, rfl⟩

theorem t2 : NextTorn s1 s2 := next_step R1 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inl ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t3 : NextTorn s2 s3 := next_step R2 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inl ⟨1, Or.inl ⟨1, by decide +kernel⟩, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t4 : NextTorn s3 s4 := next_step R2 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inl ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t5 : NextTorn s4 s5 := next_step R1 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inl ⟨by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t6 : NextTorn s5 s6 := next_step R1 <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, by decide +kernel, Q, by decide +kernel, by decide +kernel,
    by decide +kernel, by decide +kernel, [], 0, 0, 1, by decide +kernel, max_lnv, rfl, rfl⟩
where
  max_lnv : ∀ (log₂ : List Bool) (lnv₂ k₂ j₂ : Nat),
      Msg.doViewChange (s5.procs R1).viewNum log₂ lnv₂ k₂ j₂ ∈ Q →
        lnv₂ < 0 ∨ (lnv₂ = 0 ∧ log₂.length ≤ ([] : List Bool).length) := by
    intro L lnv k j hm
    simp only [Q, List.mem_cons, Msg.doViewChange.injEq, List.not_mem_nil, or_false] at hm
    rcases hm with ⟨_, rfl, rfl, _, _⟩ | ⟨_, rfl, rfl, _, _⟩ <;> simp

/-- R0 could install the START-VIEW: the step whose write tears. -/
theorem install : Step R0 s6 (installed s6) := Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
  Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl
  ⟨by decide +kernel, 1, [], 0, by decide +kernel, by decide +kernel, by decide +kernel, rfl, rfl⟩

theorem t7 : NextTorn s6 s7 := ⟨R0, Or.inr (Or.inr ⟨installed s6, install, rfl, rfl⟩)⟩

theorem t8 : NextTorn s7 s8 := next_step R0 <| Or.inl
  ⟨by decide +kernel, by decide +kernel, false, by decide +kernel, rfl, rfl⟩

theorem reachable_s8 : ReachableTorn s8 := by
  have h0 : ReachableTorn s0 := .init ⟨rfl, rfl⟩
  exact .step (.step (.step (.step (.step (.step (.step (.step h0 t1) t2) t3) t4) t5) t6) t7) t8

theorem prepare_true : Msg.prepare 0 true 1 0 ∈ s8.msgs := by decide +kernel
theorem prepare_false : Msg.prepare 0 false 1 0 ∈ s8.msgs := by decide +kernel

/-- With a crash between a step's log write and the rest of its write, S4 fails. -/
theorem torn_write_breaks_one_history : ∃ s : Sys C Bool, ReachableTorn s ∧ ¬ OneHistory s :=
  ⟨s8, reachable_s8, fun h => absurd (h.2 0 true 1 0 false 0 prepare_true prepare_false) (by decide)⟩

end Vrr.TornWrite
