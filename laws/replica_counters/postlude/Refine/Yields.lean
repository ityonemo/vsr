module

public import Counters.Restore

@[expose] public section

/-! Total correctness of a computation: `Yields P c` says that `c` returns,
and that what it returns satisfies `P`. It is stronger than `Returns P c`,
which allows `c` to raise any Erlang exception: the counters law allows a
step to crash, but liveness needs the steps a replica must take not to.

`Returns` facts carry over: a computation that `Yields Q` and `Returns P`
yields a value of both (`Yields.and_returns`). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

/-- A computation that returns a value `P` holds of, and raises nothing. -/
@[irreducible] def Yields (P : Term → Prop) (c : Except Exception Term) : Prop :=
  ∃ v, c = .ok v ∧ P v

@[simp] theorem Yields_ok {P : Term → Prop} {v : Term} : Yields P (.ok v) ↔ P v := by
  unfold Yields; simp

@[simp] theorem Yields_pure {P : Term → Prop} {v : Term} : Yields P (pure v) ↔ P v := by
  unfold Yields; simp [pure, Except.pure]

@[simp] theorem Yields_error {P : Term → Prop} {e : Exception} : Yields P (.error e) ↔ False := by
  unfold Yields; simp

theorem Yields.elim {P : Term → Prop} {c : Except Exception Term} (yields : Yields P c) :
    ∃ v, c = .ok v ∧ P v := by
  unfold Yields at yields; exact yields

theorem Yields.bind {P Q : Term → Prop} {c : Except Exception Term} {k : Term → Except Exception Term}
    (first : Yields Q c) (next : ∀ v, Q v → Yields P (k v)) : Yields P (c >>= k) := by
  obtain ⟨v, rfl, holds⟩ := first.elim
  exact next v holds

theorem Yields.mono {P Q : Term → Prop} {c : Except Exception Term}
    (holds : Yields P c) (weaker : ∀ v, P v → Q v) : Yields Q c := by
  obtain ⟨v, rfl, h⟩ := holds.elim
  simpa using weaker v h

theorem Yields.of_eq {P : Term → Prop} {c : Except Exception Term} {v : Term}
    (returned : c = .ok v) (holds : P v) : Yields P c := by
  subst returned; simpa using holds

/-- What a computation yields it returns. -/
theorem Yields.returns {P : Term → Prop} {c : Except Exception Term} (yields : Yields P c) : Returns P c := by
  obtain ⟨v, rfl, h⟩ := yields.elim
  simpa using h

/-- A computation that yields, and returns a value `Q` holds of, yields one. -/
theorem Yields.and_returns {P Q : Term → Prop} {c : Except Exception Term} (yields : Yields P c)
    (returns : Returns Q c) : Yields (fun v => P v ∧ Q v) c := by
  obtain ⟨v, rfl, h⟩ := yields.elim
  simp only [Returns_ok] at returns
  simpa using ⟨h, returns⟩

/-- A computation that raises nothing yields what it returns. -/
theorem Returns.yields {P : Term → Prop} {c : Except Exception Term} (returns : Returns P c)
    (raises : ∀ e, c ≠ .error e) : Yields P c := by
  cases c with
  | ok v => simpa using returns
  | error e => exact absurd rfl (raises e)

theorem yields_update {P : Term → Prop} {k : String} {y : Term} {es : List (Term × Term)}
    (has : ∃ x, Bound k (.map es) x) (holds : P (.map (Term.mapPut (.atom k) y es))) :
    Yields P (Erlang.maps.«update/3» (.atom k) y (.map es)) := by
  obtain ⟨x, has⟩ := has
  rw [update_bound has, Yields_ok]; exact holds

theorem yields_update_then {P : Term → Prop} {k : String} {y : Term} {es : List (Term × Term)}
    {f : Term → Except Exception Term} (has : ∃ x, Bound k (.map es) x)
    (next : Yields P (f (.map (Term.mapPut (.atom k) y es)))) :
    Yields P (Erlang.maps.«update/3» (.atom k) y (.map es) >>= f) := by
  obtain ⟨x, has⟩ := has
  rw [update_bound has]; exact next

/-! ### Conditional total correctness

`Ret G P c`: `c` returns a value `P` holds of or raises (as `Returns`), and,
given `G`, raises nothing. One proof serves both the refinement, which allows
crashes, and liveness, which supplies `G`: for a step that executes
operations, that the state machine executes each of them. -/

/-- `Returns P c`, and `Yields P c` given `G`. -/
def Ret (G : Prop) (P : Term → Prop) (c : Except Exception Term) : Prop :=
  Returns P c ∧ (G → Yields P c)

@[simp] theorem Ret_ok {G : Prop} {P : Term → Prop} {v : Term} : Ret G P (.ok v) ↔ P v := by
  simp only [Ret, Returns_ok, Yields_ok]; exact ⟨fun h => h.1, fun h => ⟨h, fun _ => h⟩⟩

@[simp] theorem Ret_pure {G : Prop} {P : Term → Prop} {v : Term} : Ret G P (pure v) ↔ P v := by
  simp only [Ret, Returns_pure, Yields_pure]; exact ⟨fun h => h.1, fun h => ⟨h, fun _ => h⟩⟩

theorem Ret_error {G : Prop} {P : Term → Prop} {e : Exception} :
    Ret G P (.error e) ↔ e ≠ .exhausted ∧ ¬ G := by
  simp [Ret]

theorem Ret.returns {G : Prop} {P : Term → Prop} {c : Except Exception Term} (ret : Ret G P c) :
    Returns P c := ret.1

theorem Ret.yields {G : Prop} {P : Term → Prop} {c : Except Exception Term} (ret : Ret G P c) (g : G) :
    Yields P c := ret.2 g

theorem Yields.ret {G : Prop} {P : Term → Prop} {c : Except Exception Term} (yields : Yields P c) :
    Ret G P c := ⟨yields.returns, fun _ => yields⟩

theorem Ret.intro {G : Prop} {P : Term → Prop} {c : Except Exception Term} (returns : Returns P c)
    (yields : G → Yields P c) : Ret G P c := ⟨returns, yields⟩

/-- A computation that returns, and raises nothing given `G`. -/
theorem Ret.of_returns {G : Prop} {P : Term → Prop} {c : Except Exception Term} (returns : Returns P c)
    (raises : G → ∀ e, c ≠ .error e) : Ret G P c :=
  ⟨returns, fun g => returns.yields (raises g)⟩

theorem Ret.bind {G : Prop} {P Q : Term → Prop} {c : Except Exception Term} {k : Term → Except Exception Term}
    (first : Ret G Q c) (next : ∀ v, Q v → Ret G P (k v)) : Ret G P (c >>= k) :=
  ⟨Returns.bind first.1 fun v h => (next v h).1, fun g => Yields.bind (first.2 g) fun v h => (next v h).2 g⟩

theorem Ret.mono {G : Prop} {P Q : Term → Prop} {c : Except Exception Term} (ret : Ret G P c)
    (weaker : ∀ v, P v → Q v) : Ret G Q c :=
  ⟨ret.1.mono weaker, fun g => (ret.2 g).mono weaker⟩

theorem Ret.and_returns {G : Prop} {P Q : Term → Prop} {c : Except Exception Term} (ret : Ret G P c)
    (returns : Returns Q c) : Ret G (fun v => P v ∧ Q v) c :=
  ⟨ret.1.and returns, fun g => (ret.2 g).and_returns returns⟩

theorem Ret.weaken {G G' : Prop} {P : Term → Prop} {c : Except Exception Term} (ret : Ret G P c)
    (stronger : G' → G) : Ret G' P c :=
  ⟨ret.1, fun g => ret.2 (stronger g)⟩

theorem lookup_of_bound {k : String} {x : Term} {es : List (Term × Term)} (h : Bound k (.map es) x) :
    Term.mapLookup es (.atom k) = some x := by
  unfold Bound at h
  rw [Term.getMapKeys_single] at h
  cases hh : Term.mapLookup es (.atom k) <;> simp_all

/-! ### `Enum.reduce/3` over a list -/

theorem yields_reduce_foldl (d : Dispatcher) (P : Term → Prop) (f : Term) (fn : Erlang.erlang.«is_function/2» f (.integer 2) = .ok Term.true)
    (step : ∀ x a, P a → Yields P (d.pure f #[x, a])) :
    ∀ (l : List Term) (a : Term), P a → Yields P (Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d (Term.list l) a f)
  | [], a, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [Term.list, fn, Except.guard_ok, Term.true, Yields_pure]
    exact holds
  | x :: rest, a, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    exact Yields.bind (step x a holds) fun a' holds' => yields_reduce_foldl d P f fn step rest a' holds'

theorem yields_reduce_list (d : Dispatcher) (P : Term → Prop) (f : Term) (fn : Erlang.erlang.«is_function/2» f (.integer 2) = .ok Term.true)
    (step : ∀ x a, P a → Yields P (d.pure f #[x, a])) (l : List Term) (a : Term) (holds : P a) :
    Yields P (Elixir.Enum.«reduce/3» d (Term.list l) a f) := by
  unfold Elixir.Enum.«reduce/3»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  exact yields_reduce_foldl d P f fn step l a holds

theorem ret_reduce_foldl_mem {G : Prop} (d : Dispatcher) (P : List Term → Term → Prop) (f : Term)
    (fn : Erlang.erlang.«is_function/2» f (.integer 2) = .ok Term.true) (l₀ : List Term)
    (step : ∀ done x a, x ∈ l₀ → P done a → Ret G (P (done ++ [x])) (d.pure f #[x, a])) :
    ∀ (l done : List Term) (a : Term), (∀ x ∈ l, x ∈ l₀) → P done a →
      Ret G (P (done ++ l)) (Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d (Term.list l) a f)
  | [], done, a, _, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [Term.list, fn, Except.guard_ok, Term.true, Ret_pure, List.append_nil]
    exact holds
  | x :: rest, done, a, sub, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    refine Ret.bind (step done x a (sub x List.mem_cons_self) holds) fun a' holds' => ?_
    have := ret_reduce_foldl_mem d P f fn l₀ step rest (done ++ [x]) a'
      (fun y hy => sub y (List.mem_cons_of_mem _ hy)) holds'
    simpa using this

theorem ret_reduce_list_mem {G : Prop} (d : Dispatcher) (P : List Term → Term → Prop) (f : Term)
    (fn : Erlang.erlang.«is_function/2» f (.integer 2) = .ok Term.true) (l : List Term)
    (step : ∀ done x a, x ∈ l → P done a → Ret G (P (done ++ [x])) (d.pure f #[x, a])) (a : Term)
    (holds : P [] a) : Ret G (P l) (Elixir.Enum.«reduce/3» d (Term.list l) a f) := by
  unfold Elixir.Enum.«reduce/3»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  simpa using ret_reduce_foldl_mem d P f fn l step l [] a (fun _ h => h) holds

end Elixir.Vsr.Laws.ReplicaCountersTest
