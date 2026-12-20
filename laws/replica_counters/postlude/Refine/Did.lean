module

public import Refine.Live

@[expose] public section

/-! What a step did. The refinement says a step of the code is matched by some
steps of the model; liveness needs to know which: that a step on a given
event moves the replica to a given view, or sends a given message to every
other replica. These are facts of the code alone: the fields a handler leaves
bound, and the effects it has emitted. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

open Elixir.Vsr.Replica in
/-- A step returns its handler's replica, with its effects and log write
reset, and the handler's effects, in order, after its write. -/
theorem step_reset {d : Dispatcher} {r e r' effs v : Term} {ps₀ ps : Vrr.ProcState Term} {Lf : List Term}
    {W : Term} (abs₀ : Abs r ps₀) (stepped : «step/2» d r e = .ok (.tuple #[r', effs]))
    (routed : «route/2» d e r = .ok v) (abs : Abs v ps) (effects : Bound "effects" v (Term.list Lf))
    (write : Bound "log_write" v W) :
    (∀ k, k ≠ "effects" → k ≠ "log_write" → ∀ x, Bound k v x → Bound k r' x) ∧
      ∃ E, effs = Term.list E ∧ ∀ x ∈ Lf, x ∈ E := by
  obtain ⟨struct₀, effects₀, write₀, -⟩ := step_matched stepped
  obtain ⟨R, rfl⟩ := abs₀.map
  obtain ⟨E, rfl⟩ := abs.map
  have matched : Term.getMapKeys [.atom "__struct__", .atom "effects", .atom "log_write"] (.map R) =
      [.atom "Elixir.Vsr.Replica", .nil, .atom "nil"] := by
    rw [Term.getMapKeys_map]
    simp [List.mapM_cons, lookup_of_bound struct₀, lookup_of_bound effects₀, lookup_of_bound write₀]
  have hw₁ : Bound "log_write" (.map (Term.mapPut (.atom "effects") .nil E)) W := write.put (by decide)
  unfold «step/2» at stepped
  simp only [matched, routed, effects, Except.pure_eq_ok, Except.ok_bind, reverse_eq, durable_of_abs abs,
    durable_of_abs abs₀, write, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound effects,
    update_bound hw₁] at stepped
  have kept : ∀ k, k ≠ "effects" → k ≠ "log_write" → ∀ x, Bound k (.map E) x →
      Bound k (.map (Term.mapPut (.atom "log_write") (.atom "nil") (Term.mapPut (.atom "effects") .nil E))) x :=
    fun k h₁ h₂ x h => (h.put (Ne.symm h₁)).put (Ne.symm h₂)
  rcases eq_cases (durableTerm ps) (durableTerm ps₀) with same | differ
  · rw [same] at stepped
    simp only [Term.true, Except.andAlso_true] at stepped
    rcases eq_cases W (.atom "nil") with nil | some
    · rw [nil] at stepped
      simp only [Term.true, Except.ok_bind, Except.ok.injEq, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq,
        and_true] at stepped
      obtain ⟨rfl, rfl⟩ := stepped
      exact ⟨kept, _, rfl, fun x h => List.mem_reverse.mpr h⟩
    · rw [some] at stepped
      simp only [Term.false, Except.ok_bind, Except.ok.injEq, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq,
        and_true] at stepped
      obtain ⟨rfl, rfl⟩ := stepped
      exact ⟨kept, _ :: Lf.reverse, rfl, fun x h => List.mem_cons_of_mem _ (List.mem_reverse.mpr h)⟩
  · rw [differ] at stepped
    simp only [Term.false, Except.andAlso_false, Except.ok_bind, Except.ok.injEq, Term.tuple.injEq,
      Array.mk.injEq, List.cons.injEq, and_true] at stepped
    obtain ⟨rfl, rfl⟩ := stepped
    exact ⟨kept, _ :: Lf.reverse, rfl, fun x h => List.mem_cons_of_mem _ (List.mem_reverse.mpr h)⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
