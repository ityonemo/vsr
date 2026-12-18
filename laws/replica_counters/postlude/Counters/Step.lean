module

public import Counters.Helpers

@[expose] public section

/-! From what a handler returns to what `step/2` returns. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

/-- What the counters law checks of a replica: its op-number is its log's
length, and its commit-number is at most its op-number in Erlang's term
order; and its effects are a proper list, for `step/2` to reverse. -/
structure Final (v : Term) : Prop where
  struct : Bound "__struct__" v (.atom "Elixir.Vsr.Replica")
  counters : ∃ L C, Bound "log" v (Term.list L) ∧ Bound "op_number" v (.integer L.length) ∧
    Bound "commit_number" v C ∧ Erlang.erlang.«=</2» C (.integer L.length) = .ok Term.true
  effects : ∃ E, Bound "effects" v (Term.list E)

theorem Final.map {v : Term} (holds : Final v) : ∃ entries, v = .map entries := by
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons holds.struct
  exact ⟨entries, rfl⟩

theorem Final.of_base {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C)
    (length : L.length = O) (le : Erlang.erlang.«=</2» C (.integer O) = .ok Term.true) : Final v := by
  subst length
  exact ⟨base.struct, ⟨L, C, base.log, base.op, base.commit, le⟩, base.effects⟩

theorem Final.of_good {v : Term} {L : List Term} {O C : Int} (base : Base v L O (.integer C))
    (good : Good L O C) : Final v := by
  obtain ⟨length, -, le⟩ := good
  exact Final.of_base base length (by simp [le])

theorem Final.of_rep {v : Term} (holds : Rep v) : Final v := by
  obtain ⟨L, O, C, base, good⟩ := holds
  exact Final.of_good base good

theorem Final.put_effects {entries : List (Term × Term)} (E : List Term) (holds : Final (.map entries)) :
    Final (.map (Term.mapPut (.atom "effects") (Term.list E) entries)) := by
  obtain ⟨struct, ⟨L, C, log, op, commit, le⟩, -⟩ := holds
  exact ⟨struct.put (by decide), ⟨L, C, log.put (by decide), op.put (by decide), commit.put (by decide), le⟩,
    ⟨E, Bound.put_same⟩⟩

open Elixir.Vsr.Replica in
theorem emit_final {v : Term} (holds : Final v) (x : Term) : Returns Final («emit/2» v x) := by
  obtain ⟨entries, rfl⟩ := holds.map
  obtain ⟨E, effects⟩ := holds.effects
  unfold «emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Returns_ok]
  exact holds.put_effects (x :: E)

theorem Final.put_log_write {entries : List (Term × Term)} (y : Term) (holds : Final (.map entries)) :
    Final (.map (Term.mapPut (.atom "log_write") y entries)) := by
  obtain ⟨struct, ⟨L, C, log, op, commit, le⟩, ⟨E, effects⟩⟩ := holds
  exact ⟨struct.put (by decide), ⟨L, C, log.put (by decide), op.put (by decide), commit.put (by decide), le⟩,
    ⟨E, effects.put (by decide)⟩⟩

open Elixir.Vsr.Replica in
theorem emit_persist_final {v : Term} (holds : Final v) : Returns Final («emit_persist/1» v) := by
  obtain ⟨entries, rfl⟩ := holds.map
  unfold «emit_persist/1»
  dsimp only
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := Final) ?_ fun v' final' => ?_
  · rcases update_cases (.atom "log_write") (.atom "nil") entries with updated | ⟨e, raised, ne⟩
    · rw [updated, Returns_ok]; exact holds.put_log_write _
    · rw [raised, Returns_error]; exact ne
  refine Returns.bind (durable_total _) fun _ _ => ?_
  refine read_total _ _ _ (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback))
    fun _ => ?_
  exact emit_final final' _

/-- What the counters law needs of a step: it returns `{stepped, effects}`
with consistent counters. -/
def Stepped (v : Term) : Prop :=
  ∃ stepped effects, v = .tuple #[stepped, effects] ∧
    Elixir.Vsr.Laws.ReplicaProperties.«counters_consistent?/1» stepped = .ok (.atom "true")

open Elixir.Vsr.Laws.ReplicaProperties in
theorem counters_of_final {v : Term} (holds : Final v) : «counters_consistent?/1» v = .ok (.atom "true") := by
  obtain ⟨struct, ⟨L, C, log, op, commit, le⟩, -⟩ := holds
  unfold «counters_consistent?/1»
  simp only [struct, log, op, commit, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»,
    Erlang.erlang.«==/2_integers», ite_true, Except.andAlso_true]
  exact le

theorem keeps_of_returns (d : Dispatcher) (replica event : Term)
    (returns : Returns Stepped (Elixir.Vsr.Replica.«step/2» d replica event)) :
    Elixir.Vsr.Laws.ReplicaProperties.«step_keeps_counters?/2» d replica event = .ok (.atom "true") := by
  unfold Elixir.Vsr.Laws.ReplicaProperties.«step_keeps_counters?/2»
    Elixir.Vsr.Laws.ReplicaProperties.«safe_step/2»
  cases h : Elixir.Vsr.Replica.«step/2» d replica event with
  | ok v =>
    rw [h, Returns_ok] at returns
    obtain ⟨stepped, effects, rfl, consistent⟩ := returns
    simpa using consistent
  | error e =>
    rw [h, Returns_error] at returns
    cases e with
    | exhausted => exact absurd rfl returns
    | _ => rfl

theorem reverse_total (d : Dispatcher) (l : List Term) : Total (Elixir.Enum.«reverse/1» d (Term.list l)) := by
  unfold Elixir.Enum.«reverse/1»
  match l with
  | [] => simp
  | [_] => simp
  | [_, _] => simp
  | a :: b :: c :: rest =>
    simp only
    rw [Erlang.lists.«reverse/2_lists»]
    simp

open Elixir.Vsr.Replica in
/-- A step whose handler returns a replica with consistent counters returns
`{stepped, effects}` with consistent counters. -/
theorem step_of_route (d : Dispatcher) {r event : Term}
    (route : ∀ entries, r = .map entries → Bound "effects" r .nil → Returns Final («route/2» d event r)) :
    Returns Stepped («step/2» d r event) := by
  unfold «step/2»
  simp only []
  split
  · rename_i matched
    obtain ⟨entries, rfl, -, found⟩ := Term.getMapKeys_eq_cons matched
    have effects : Bound "effects" (.map entries) .nil := by
      unfold Bound
      rw [Term.getMapKeys_single, found (.atom "effects", .nil) (by simp)]
      rfl
    refine Returns.bind (durable_total _) fun durable _ => ?_
    refine Returns.bind (route entries rfl effects) fun stepped final => ?_
    refine Returns.bind (durable_total _) fun durable' _ => ?_
    refine Returns.bind (Q := fun _ => True) (andAlso_total _ (by simp [Erlang.erlang.«==/2»])
      (read_total _ _ _ (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback))
        fun _ => by simp [Erlang.erlang.«==/2»])) fun _ _ => ?_
    refine Returns.bind (Q := Final) ?_ fun persisted pfinal => ?_
    · split
      all_goals first
        | exact emit_persist_final final
        | (simp only [Except.pure_eq_ok, Returns_ok]; exact final)
        | simp
    · obtain ⟨entries'', rfl⟩ := pfinal.map
      obtain ⟨l, effects⟩ := pfinal.effects
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound effects,
        Except.ok_bind, Except.pure_eq_ok, effects]
      refine Returns.bind (reverse_total d l) fun reversed _ => ?_
      simp only [Returns_ok]
      exact ⟨_, _, rfl, counters_of_final (pfinal.put_effects [])⟩
  · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
