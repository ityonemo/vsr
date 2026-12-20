module

public import Refine.Request

@[expose] public section

/-! What the new primary takes from its DO-VIEW-CHANGEs (§6.3): the log of the
largest last-normal view, then the largest op-number, and the largest
commit-number. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- The DO-VIEW-CHANGE term `m` of view `w` from `q`, with the log `L` of the
commands `cmds`. -/
structure DvcAt (ids : Vrr.Replica c → Term) (m : Term) (w : Nat) (L cmds : List Term) (lnv k : Nat)
    (q : Vrr.Replica c) : Prop where
  struct : Bound "__struct__" m (.atom "Elixir.Vsr.Message.DoViewChange")
  view : Bound "view" m (.integer w)
  log : Bound "log" m (Term.list L)
  entries : LogAbs 1 L cmds
  lnv : Bound "last_normal_view" m (.integer lnv)
  commit : Bound "commit_number" m (.integer k)
  sender : Bound "from" m (ids q)

theorem MsgAbs.dvc {ids : Vrr.Replica c → Term} {to m : Term} {w lnv k j : Nat} {cmds : List Term}
    (abs : MsgAbs ids to m (.doViewChange w cmds lnv k j)) :
    ∃ L q, q.val = j ∧ DvcAt ids m w L cmds lnv k q := by
  rcases abs with ⟨_, _, _, _, -, -, -, -, h⟩ | ⟨_, _, _, -, -, -, -, h⟩ | ⟨_, _, -, -, -, h⟩ |
    ⟨_, _, -, -, -, h⟩ | ⟨v, L, cmds', lnv', k', q, s, hv, hl, ha, -, hn, hk, hf, h⟩ |
    ⟨_, _, _, _, -, -, -, -, -, -, h⟩ | ⟨_, _, _, -, -, -, -, h⟩ | ⟨_, _, _, _, _, _, -, -, -, -, -, -, -, h⟩
  all_goals first | (simp at h; done) | skip
  simp only [Vrr.Msg.doViewChange.injEq] at h
  obtain ⟨rfl, rfl, rfl, rfl, rfl⟩ := h
  exact ⟨L, q, rfl, s, hv, hl, ha, hn, hk, hf⟩

/-- A DO-VIEW-CHANGE term and the model message it is, on the network. -/
def DvcRel (ids : Vrr.Replica c → Term) (w : Nat) (msgs : List (Vrr.Msg Term)) (m : Term)
    (M : Vrr.Msg Term) : Prop :=
  ∃ L cmds lnv k q, M = .doViewChange w cmds lnv k q.val ∧ DvcAt ids m w L cmds lnv k q ∧ M ∈ msgs

/-- The rank of a DO-VIEW-CHANGE (§6.3): its last-normal view, then its op-number. -/
def rank : Vrr.Msg Term → Nat × Nat
  | .doViewChange _ log lnv _ _ => (lnv, log.length)
  | _ => (0, 0)

/-- Ranked no higher. -/
abbrev RankLE (x y : Nat × Nat) : Prop := x.1 < y.1 ∨ (x.1 = y.1 ∧ x.2 ≤ y.2)

theorem RankLE.refl (x : Nat × Nat) : RankLE x x := .inr ⟨rfl, Nat.le_refl _⟩

theorem RankLE.trans {x y z : Nat × Nat} (a : RankLE x y) (b : RankLE y z) : RankLE x z := by
  unfold RankLE at *; omega

open Elixir.Vsr.Replica in
theorem log_rank_eq {ids : Vrr.Replica c → Term} {m : Term} {w lnv k : Nat} {L cmds : List Term}
    {q : Vrr.Replica c} (at_ : DvcAt ids m w L cmds lnv k q) :
    «log_rank/1» m = .ok (.tuple #[.integer lnv, .integer cmds.length]) := by
  obtain ⟨E, rfl, -⟩ := Term.getMapKeys_eq_cons at_.struct
  unfold «log_rank/1»
  simp only [at_.lnv, at_.log, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»,
    at_.entries.length]

theorem gt_ranks (a b x y : Nat) :
    Erlang.erlang.«>/2» (.tuple #[.integer a, .integer b]) (.tuple #[.integer x, .integer y]) =
      .ok (if RankLE (a, b) (x, y) then Term.false else Term.true) := by
  simp only [Erlang.erlang.«>/2», Term.compare_tuple]
  simp only [List.compareLex, Term.compare_integers, Array.size, List.length, Ord.compare, compareOfLessAndEq,
    Ordering.then, RankLE]
  have one : ¬ (0 + 1 + 1 < 0 + 1 + 1) := by omega
  simp only [one, ↓reduceIte, if_true]
  by_cases h1 : (a : Int) < x
  · have : RankLE (a, b) (x, y) := .inl (by simp; omega)
    simp [h1, this]
  by_cases h2 : (a : Int) = x
  · have ax : a = x := by omega
    subst ax
    by_cases h3 : (b : Int) < y
    · have : RankLE (a, b) (a, y) := .inr ⟨rfl, by simp; omega⟩
      simp [h3, this] <;> omega
    by_cases h4 : (b : Int) = y
    · have : RankLE (a, b) (a, y) := .inr ⟨rfl, by simp; omega⟩
      simp [h3, h4, this] <;> omega
    · have : ¬ RankLE (a, b) (a, y) := by simp; omega
      simp [h3, h4, this] <;> omega
  · have : ¬ RankLE (a, b) (x, y) := by simp; omega
    simp [h1, h2, this]

/-- Two lists related element by element. -/
inductive Pairs {α β : Type} (R : α → β → Prop) : List α → List β → Prop where
  | nil : Pairs R [] []
  | cons {a b as bs} : R a b → Pairs R as bs → Pairs R (a :: as) (b :: bs)

/-- The comparison of `best_do_view_change/1`. -/
abbrev bestFn : Term := .function false "Elixir.Vsr.Replica" "-best_do_view_change/1-fun-0-" 2 #[]

/-- Folding the comparison over `rest` keeps the first message of the highest
rank (§6.3). -/
theorem best_fold (depth : Nat) {ids : Vrr.Replica c → Term} {w : Nat} {msgs : List (Vrr.Msg Term)} :
    ∀ (rest : List Term) (Qr : List (Vrr.Msg Term)) (acc : Term) (Ma : Vrr.Msg Term),
      Pairs (DvcRel ids w msgs) rest Qr → DvcRel ids w msgs acc Ma →
      Yields (fun b => ∃ Mb, DvcRel ids w msgs b Mb ∧ (Mb = Ma ∨ Mb ∈ Qr) ∧ RankLE (rank Ma) (rank Mb) ∧
          ∀ M ∈ Qr, RankLE (rank M) (rank Mb))
        (Elixir.Enum.«-reduce/3-lists^foldl/2-/3» (disp depth) (Term.list rest) acc bestFn)
  | [], [], acc, Ma, _, hacc => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [Term.list, show Erlang.erlang.«is_function/2» bestFn (.integer 2) = .ok Term.true from rfl,
      Except.guard_ok, Term.true, Yields_pure]
    exact ⟨Ma, hacc, .inl rfl, RankLE.refl _, by simp⟩
  | x :: rest, Mx :: Qr, acc, Ma, .cons hx hrest, hacc => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-best_do_view_change/1-fun-0-/2».pure]
    unfold Elixir.Vsr.Replica.«-best_do_view_change/1-fun-0-/2»
    obtain ⟨Lx, cx, lx, kx, qx, rfl, atx, inx⟩ := hx
    obtain ⟨La, ca, la, ka, qa, rfl, ata, ina⟩ := hacc
    simp only [log_rank_eq atx, log_rank_eq ata, Except.ok_bind, gt_ranks]
    by_cases le : RankLE (lx, cx.length) (la, ca.length)
    · simp only [le, ↓reduceIte, Term.false, Except.pure_eq_ok, Except.ok_bind]
      refine (best_fold depth rest Qr acc _ hrest ⟨La, ca, la, ka, qa, rfl, ata, ina⟩).mono ?_
      rintro b ⟨Mb, rel, which, above, all⟩
      refine ⟨Mb, rel, which.imp_right (List.mem_cons_of_mem _), above, fun M hM => ?_⟩
      rcases List.mem_cons.mp hM with rfl | hM
      · exact RankLE.trans le above
      · exact all M hM
    · simp only [le, ↓reduceIte, Term.true, Except.pure_eq_ok, Except.ok_bind]
      have lt : RankLE (la, ca.length) (lx, cx.length) := by unfold RankLE at *; simp at le ⊢; omega
      refine (best_fold depth rest Qr x _ hrest ⟨Lx, cx, lx, kx, qx, rfl, atx, inx⟩).mono ?_
      rintro b ⟨Mb, rel, which, above, all⟩
      refine ⟨Mb, rel, ?_, RankLE.trans lt above, fun M hM => ?_⟩
      · rcases which with rfl | h
        · exact .inr List.mem_cons_self
        · exact .inr (List.mem_cons_of_mem _ h)
      rcases List.mem_cons.mp hM with rfl | hM
      · exact above
      · exact all M hM

/-- The step of `maybe_start_view/1`'s commit-number. -/
abbrev commitFn : Term := .function false "Elixir.Vsr.Replica" "-maybe_start_view/1-fun-0-" 2 #[]

/-- Folding `max` over the commit-numbers gives the model's largest one (§6.3). -/
theorem commit_fold (depth : Nat) {ids : Vrr.Replica c → Term} {w : Nat} {msgs : List (Vrr.Msg Term)} :
    ∀ (ms : List Term) (Q : List (Vrr.Msg Term)) (a : Nat), Pairs (DvcRel ids w msgs) ms Q →
      Yields (· = .integer (((Q.map Vrr.dvcCommit).foldl max a : Nat) : Int))
        (Elixir.Enum.«-reduce/3-lists^foldl/2-/3» (disp depth) (Term.list ms) (.integer a) commitFn)
  | [], [], a, _ => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [Term.list, show Erlang.erlang.«is_function/2» commitFn (.integer 2) = .ok Term.true from rfl,
      Except.guard_ok, Term.true, Yields_pure, List.map_nil, List.foldl_nil]
  | x :: ms, M :: Q, a, .cons hx rest => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-maybe_start_view/1-fun-0-/2».pure]
    unfold Elixir.Vsr.Replica.«-maybe_start_view/1-fun-0-/2»
    obtain ⟨Lx, cx, lx, kx, qx, rfl, atx, -⟩ := hx
    obtain ⟨E, rfl, -⟩ := Term.getMapKeys_eq_cons atx.struct
    simp only [atx.commit, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«max/2_integers»]
    have : max (kx : Int) a = ((max a kx : Nat) : Int) := by omega
    rw [this]
    simpa [Vrr.dvcCommit] using commit_fold depth ms Q (max a kx) rest

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
