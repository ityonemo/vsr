module

public import Counters.Basic

@[expose] public section

/-! The `Enum` functions the handlers call on proper lists return, or raise an
Erlang exception, whenever the functions they are given do. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

theorem reduce_foldl (d : Dispatcher) (P : Term → Prop) (f : Term)
    (step : ∀ x a, P a → Returns P (d.pure f #[x, a])) :
    ∀ (l : List Term) (a : Term), P a → Returns P (Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d (Term.list l) a f)
  | [], a, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [Term.list, Erlang.erlang.«is_function/2»]
    split <;> simp_all [Erlang.erlang.«error/2»] <;> split <;> simp_all
  | x :: rest, a, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    exact Returns.bind (step x a holds) fun a' holds' => reduce_foldl d P f step rest a' holds'

theorem reduce_list (d : Dispatcher) (P : Term → Prop) (f : Term)
    (step : ∀ x a, P a → Returns P (d.pure f #[x, a])) (l : List Term) (a : Term) (holds : P a) :
    Returns P (Elixir.Enum.«reduce/3» d (Term.list l) a f) := by
  unfold Elixir.Enum.«reduce/3»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  exact reduce_foldl d P f step l a holds

/-- A proper list. -/
def IsList (v : Term) : Prop := ∃ l, v = Term.list l

theorem filter_list (d : Dispatcher) (f : Term) (each : ∀ x, Total (d.pure f #[x])) :
    ∀ l : List Term, Returns IsList (Elixir.Enum.«filter_list/2» d (Term.list l) f)
  | [] => by unfold Elixir.Enum.«filter_list/2»; simp [IsList]; exact ⟨[], rfl⟩
  | x :: rest => by
    unfold Elixir.Enum.«filter_list/2»
    refine Returns.bind (each x) fun kept _ => ?_
    simp only [Except.guard_ok]
    split
    · exact filter_list d f each rest
    · refine Returns.bind (filter_list d f each rest) fun tail ⟨l, tail_eq⟩ => ?_
      subst tail_eq
      simp only [Returns_pure]
      exact ⟨x :: l, rfl⟩

theorem filter (d : Dispatcher) (f : Term) (each : ∀ x, Total (d.pure f #[x])) (l : List Term) :
    Returns IsList (Elixir.Enum.«filter/2» d (Term.list l) f) := by
  unfold Elixir.Enum.«filter/2»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  exact filter_list d f each l

/-- A pair of a proper list and an accumulator. -/
def ListPair (v : Term) : Prop := ∃ l a, v = .tuple #[Term.list l, a]

theorem mapfoldl (d : Dispatcher) (f : Term) (each : ∀ x a, Total (d.pure f #[x, a])) :
    ∀ (l : List Term) (a : Term),
      Returns ListPair (Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3» d (Term.list l) a f)
  | [], a => by
    unfold Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3»
    simp only [Term.list, Erlang.erlang.«is_function/2»]
    split <;> simp_all [Erlang.erlang.«error/2»] <;> split <;> simp_all [ListPair]
    all_goals first | exact ⟨[], a, rfl⟩ | exact ⟨[], rfl⟩
  | x :: rest, a => by
    unfold Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3»
    refine Returns.bind (each x a) fun r _ => ?_
    split
    · refine Returns.bind (mapfoldl d f each rest _) fun r' ⟨l', a', r'_eq⟩ => ?_
      subst r'_eq
      simp only [Returns_pure]
      exact ⟨_ :: l', a', rfl⟩
    · simp

theorem map_reduce (d : Dispatcher) (f : Term) (each : ∀ x a, Total (d.pure f #[x, a]))
    (l : List Term) (a : Term) :
    Returns ListPair (Elixir.Enum.«map_reduce/3» d (Term.list l) a f) := by
  unfold Elixir.Enum.«map_reduce/3»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  exact mapfoldl d f each l a

theorem drop_list_eq : ∀ (l : List Term) (n : Nat),
    Elixir.Enum.«drop_list/2» (Term.list l) (.integer n) = .ok (Term.list (l.drop n))
  | l, 0 => by unfold Elixir.Enum.«drop_list/2»; cases l <;> rfl
  | [], n + 1 => by unfold Elixir.Enum.«drop_list/2»; rfl
  | x :: rest, n + 1 => by
    unfold Elixir.Enum.«drop_list/2»
    have step : Erlang.erlang.«-/2» (.integer ((n + 1 : Nat) : Int)) (.integer 1) = .ok (.integer (n : Int)) := by
      simp
    simp only [step, Except.ok_bind, drop_list_eq rest n, List.drop_succ_cons]

theorem drop_eq (d : Dispatcher) (l : List Term) (n : Int) (nonneg : 0 ≤ n) :
    Elixir.Enum.«drop/2» d (Term.list l) (.integer n) = .ok (Term.list (l.drop n.toNat)) := by
  unfold Elixir.Enum.«drop/2»
  have : (n.toNat : Int) = n := Int.toNat_of_nonneg nonneg
  simp only [Erlang.erlang.«is_list/1_list», Except.andAlso_true, Erlang.erlang.«is_integer/1»,
    Erlang.erlang.«>=/2_integers», nonneg, ite_true, Except.guard_ok, Term.true]
  rw [← this, drop_list_eq]
  simp [this]

theorem take_list_eq : ∀ (l : List Term) (n : Nat),
    Elixir.Enum.«take_list/2» (Term.list l) (.integer n) = .ok (Term.list (l.take n))
  | l, 0 => by unfold Elixir.Enum.«take_list/2»; cases l <;> rfl
  | [], n + 1 => by unfold Elixir.Enum.«take_list/2»; rfl
  | x :: rest, n + 1 => by
    unfold Elixir.Enum.«take_list/2»
    have step : Erlang.erlang.«-/2» (.integer ((n + 1 : Nat) : Int)) (.integer 1) = .ok (.integer (n : Int)) := by
      simp
    simp only [step, Except.ok_bind, take_list_eq rest n, List.take_succ_cons]
    rfl

theorem take_eq (d : Dispatcher) (l : List Term) (n : Int) (nonneg : 0 ≤ n) :
    Elixir.Enum.«take/2» d (Term.list l) (.integer n) = .ok (Term.list (l.take n.toNat)) := by
  have : (n.toNat : Int) = n := Int.toNat_of_nonneg nonneg
  rw [← this]
  generalize n.toNat = k
  unfold Elixir.Enum.«take/2»
  cases k with
  | zero => simp
  | succ k =>
    have pos : (0 : Int) < ((k + 1 : Nat) : Int) := by omega
    simp only [Erlang.erlang.«is_list/1_list», Except.andAlso_true, Erlang.erlang.«is_integer/1»,
      Erlang.erlang.«>/2_integers», pos, ite_true, Except.guard_ok, Term.true]
    rw [take_list_eq]
    simp

theorem member_total (d : Dispatcher) (x : Term) (l : List Term) :
    Total (Elixir.Enum.«member?/2» d (Term.list l) x) := by
  unfold Elixir.Enum.«member?/2»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true, Erlang.lists.«member/2_list»]
  split <;> simp

/-- `MapSet.to_list/1` of a set whose map is `M`. -/
theorem mapset_to_list (d : Dispatcher) {R : Term} {M : List (Term × Term)}
    (set : Term.getMapKeys [.atom "__struct__", .atom "map"] R = [.atom "Elixir.MapSet", .map M]) :
    ∃ l, Elixir.MapSet.«to_list/1» d R = .ok (Term.list l) := by
  unfold Elixir.MapSet.«to_list/1» Erlang.sets.«to_list/1»
  simp only [set, Erlang.maps.«keys/1»]
  exact ⟨_, rfl⟩

theorem values_eq (entries : List (Term × Term)) :
    ∃ l, Erlang.maps.«values/1» (.map entries) = .ok (Term.list l) := ⟨_, rfl⟩

theorem lists_reverse (l : List Term) : ∃ l', Erlang.lists.«reverse/1» (Term.list l) = .ok (Term.list l') := by
  unfold Erlang.lists.«reverse/1»
  match l with
  | [] => exact ⟨[], rfl⟩
  | [a] => exact ⟨[a], rfl⟩
  | [a, b] => exact ⟨[b, a], rfl⟩
  | a :: b :: c :: rest =>
    simp only [Term.list_cons]
    rw [Erlang.lists.«reverse/2_lists»]
    exact ⟨_, rfl⟩

theorem sort_desc (d : Dispatcher) (l : List Term) :
    ∃ l', Elixir.Enum.«sort/2» d (Term.list l) (.atom "desc") = .ok (Term.list l') := by
  unfold Elixir.Enum.«sort/2»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  simp only [Erlang.lists.«sort/1», Term.properList?_list, Except.ok_bind]
  exact lists_reverse _

end Elixir.Vsr.Laws.ReplicaCountersTest
