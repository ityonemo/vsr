module

public import Counters.Lists

@[expose] public section

/-! The helpers of `Vsr.Replica` that every handler calls: choosing the
primary, and emitting effects. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

theorem configuration_primary (d : Dispatcher) (nodes : List Term) (view : Term) :
    Total (Elixir.Vsr.Configuration.«primary/2» d (Term.list nodes) view) := by
  unfold Elixir.Vsr.Configuration.«primary/2»
  simp only []
  by_cases typed : ∃ n : Int, view = .integer n ∧ 0 ≤ n
  · obtain ⟨n, rfl, nonneg⟩ := typed
    simp only [Erlang.erlang.«is_integer/1», Except.andAlso_true, Erlang.erlang.«>=/2_integers», nonneg,
      ite_true, Except.guard_ok, Term.true]
    unfold Elixir.Enum.«sort/1»
    simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true, Erlang.lists.«sort/1»,
      Term.properList?_list, Except.ok_bind, Erlang.erlang.«length/1_list»]
    by_cases empty : ((Term.sort nodes).length : Int) = 0
    · simp [Erlang.erlang.«rem/2», empty]
    · rw [Erlang.erlang.«rem/2_nonneg» _ _ nonneg empty]
      simp only [Except.ok_bind]
      rw [drop_eq d _ _ (Int.emod_nonneg _ empty)]
      simp only [Except.ok_bind, Erlang.erlang.«hd/1»]
      split <;> simp
  · simp only [not_exists, not_and] at typed
    cases view with
    | integer n =>
      have negative : ¬ 0 ≤ n := fun h => typed n rfl h
      simp [Erlang.erlang.«is_integer/1», negative]
    | _ => simp [Erlang.erlang.«is_integer/1»]

/-- Reading a field a term may not bind: the read returns, or raises `badkey`
or `badmap`. -/
theorem read_total (c : Except Exception Term) (k : Term → Except Exception Term) (P : Term → Prop)
    (read : Total c) (next : ∀ x, Returns P (k x)) : Returns P (c >>= k) :=
  Returns.bind read fun x _ => next x

macro "fallback" : tactic =>
  `(tactic| (simp only [Erlang.elixir_erl_pass.«no_parens_remote/2», Except.ok_bind]
             repeat' (first | (simp_all; done) | (split) | (simp only [Except.ok_bind]))))

open Elixir.Vsr.Replica in
theorem primary_for_view_total (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (view : Term) : Total («primary_for_view/2» d view v) := by
  obtain ⟨R, M, replicas, set⟩ := base.replicas
  obtain ⟨keys, keys_eq⟩ := mapset_to_list d set
  unfold «primary_for_view/2»
  simp only [replicas, Except.pure_eq_ok, Except.ok_bind, keys_eq]
  split
  · simp only [Except.pure_eq_ok, Except.ok_bind]
    exact configuration_primary d (_ :: keys) view
  · fallback

open Elixir.Vsr.Replica in
theorem primary_total (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) : Total («primary/1» d v) := by
  unfold «primary/1»
  simp only []
  split
  · simp
  · split
    · simp only [Except.pure_eq_ok, Except.ok_bind]
      exact primary_for_view_total d base _
    · fallback

open Elixir.Vsr.Replica in
theorem primary?_total (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) : Total («primary?/1» d v) := by
  unfold «primary?/1»
  simp only []
  split
  · simp only [Except.pure_eq_ok, Except.ok_bind]
    exact Returns.bind (primary_total d base) fun _ _ => by simp [Erlang.erlang.«==/2»]
  · fallback

open Elixir.Vsr.Replica in
theorem normal_primary?_total (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) : Total («normal_primary?/1» d v) := by
  unfold «normal_primary?/1»
  simp only []
  split
  · simp only [Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«==/2», Except.andAlso_eq]
    split
    · exact primary?_total d base
    · simp
    · simp
  · fallback

open Elixir.Vsr.Replica in
theorem emit_base {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) (x : Term) :
    Returns (Base · L O C) («emit/2» v x) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨E, effects⟩ := base.effects
  unfold «emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Returns_ok]
  exact base.put_effects (x :: E)

open Elixir.Vsr.Replica in
theorem durable_total (v : Term) : Total («durable_state/1» v) := by
  unfold «durable_state/1»
  simp only []
  repeat' (split <;> try simp only [Except.pure_eq_ok, Except.ok_bind, Except.error_bind, Returns_ok,
    Returns_error, Erlang.elixir_erl_pass.«no_parens_remote/2»])
  all_goals simp

theorem update_other_base {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term}
    {s : String} (y : Term) (base : Base (.map entries) L O C) (other : s ∉ tracked := by decide) :
    Returns (Base · L O C) (Erlang.maps.«update/3» (.atom s) y (.map entries)) := by
  rcases update_cases (.atom s) y entries with updated | ⟨e, raised, ne⟩
  · rw [updated, Returns_ok]; exact base.put other
  · rw [raised, Returns_error]; exact ne

open Elixir.Vsr.Replica in
theorem emit_persist_base {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) :
    Returns (Base · L O C) («emit_persist/1» v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «emit_persist/1»
  dsimp only
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (update_other_base _ base) fun v' base' => ?_
  refine Returns.bind (durable_total _) fun _ _ => ?_
  refine read_total _ _ _ (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback))
    fun _ => ?_
  exact emit_base base' _

open Elixir.Vsr.Replica in
theorem send_to_base {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) (node message : Term) :
    Returns (Base · L O C) («send_to/3» v node message) := by
  unfold «send_to/3»
  exact Returns.bind (emit_persist_base base) fun v' base' => emit_base base' _

open Elixir.Vsr.Replica in
theorem broadcast_base (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C)
    (message : Term) :
    Returns (Base · L O C) («broadcast/2» (Dispatcher.ofTable Erlang.program.fun_table depth) v message) := by
  obtain ⟨R, M, replicas, set⟩ := base.replicas
  obtain ⟨keys, keys_eq⟩ := mapset_to_list (Dispatcher.ofTable Erlang.program.fun_table depth) set
  unfold «broadcast/2»
  simp only [replicas, Except.pure_eq_ok, Except.ok_bind, keys_eq]
  refine Returns.bind (emit_persist_base base) fun v' base' => ?_
  refine reduce_list _ (Base · L O C) _ (fun x a holds => ?_) keys v' base'
  simp only [Erlang.program.«Elixir.Vsr.Replica:-broadcast/2-fun-0-/2».pure]
  exact emit_base holds _

open Elixir.Vsr.Replica in
theorem reset_timer_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) :
    Returns (Base · L O C) («reset_primary_inactivity_timer/1» d v) := by
  unfold «reset_primary_inactivity_timer/1»
  refine Returns.bind (normal_primary?_total d base) fun _ _ => ?_
  simp only [Except.guard_ok]
  split <;> exact emit_base base _

/-! ### Struct updates -/

theorem update_votes_base {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term}
    (S : List Term) (base : Base (.map entries) L O C) :
    Returns (Base · L O C) (Erlang.maps.«update/3» (.atom "start_view_changes") (Term.list S) (.map entries)) := by
  obtain ⟨S', votes⟩ := base.votes
  rw [update_bound votes, Returns_ok]; exact base.put_votes S

theorem update_dvcs_base {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term}
    (D : List (Term × Term)) (base : Base (.map entries) L O C) :
    Returns (Base · L O C) (Erlang.maps.«update/3» (.atom "do_view_changes") (.map D) (.map entries)) := by
  obtain ⟨D', dvcs⟩ := base.dvcs
  rw [update_bound dvcs, Returns_ok]; exact base.put_dvcs D

theorem update_table_base {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term}
    (T : List (Term × Term)) (base : Base (.map entries) L O C) :
    Returns (Base · L O C) (Erlang.maps.«update/3» (.atom "client_table") (.map T) (.map entries)) := by
  obtain ⟨T', table⟩ := base.table
  rw [update_bound table, Returns_ok]; exact base.put_table T

theorem update_log_base {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term}
    (L' : List Term) (base : Base (.map entries) L O C) :
    Returns (Base · L' O C) (Erlang.maps.«update/3» (.atom "log") (Term.list L') (.map entries)) := by
  rw [update_bound base.log, Returns_ok]; exact base.put_log L'

theorem update_op_base {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term}
    (O' : Int) (base : Base (.map entries) L O C) :
    Returns (Base · L O' C) (Erlang.maps.«update/3» (.atom "op_number") (.integer O') (.map entries)) := by
  rw [update_bound base.op, Returns_ok]; exact base.put_op O'

theorem update_commit_base {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term}
    (C' : Term) (base : Base (.map entries) L O C) :
    Returns (Base · L O C') (Erlang.maps.«update/3» (.atom "commit_number") C' (.map entries)) := by
  rw [update_bound base.commit, Returns_ok]; exact base.put_commit C'

end Elixir.Vsr.Laws.ReplicaCountersTest
