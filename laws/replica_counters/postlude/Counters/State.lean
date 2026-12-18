module

public import Counters.Normal

@[expose] public section

/-! State transfer keeps a replica's counters: GET-STATE, NEW-STATE. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

theorem append_lists (a b : List Term) :
    Erlang.erlang.«++/2» (Term.list a) (Term.list b) = .ok (Term.list (a ++ b)) := by
  rw [Erlang.erlang.«++/2_list»]
  congr 1
  induction a with
  | nil => rfl
  | cons y ys ih => simp only [List.foldr_cons, List.cons_append, ih]

theorem map_new_map (d : Dispatcher) (l : List Term) : Returns IsMap (Elixir.Map.«new/1» d (Term.list l)) := by
  unfold Elixir.Map.«new/1»
  dsimp only
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true, Erlang.maps.«from_list/1»]
  split <;> simp [IsMap]

open Elixir.Vsr.Replica in
theorem rebuild_client_table_base (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) (nonneg : 0 ≤ C) :
    Returns (Base · L O (.integer C)) («rebuild_client_table/1» (disp depth) v) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «rebuild_client_table/1»
  simp only [table, Erlang.maps.«to_list/1», Except.pure_eq_ok, Except.ok_bind]
  refine Returns.bind (Q := IsList) (filter _ _ (fun x => ?_) _) fun l listed => ?_
  · simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-rebuild_client_table/1-fun-0-/1».pure]
    unfold «-rebuild_client_table/1-fun-0-/1»
    split <;> simp [Erlang.erlang.«/=/2»]
  obtain ⟨l, rfl⟩ := listed
  refine Returns.bind (map_new_map _ l) fun t mapped => ?_
  simp only [base.log, base.commit, Except.pure_eq_ok, Except.ok_bind]
  rw [drop_eq _ L C nonneg]
  simp only [Except.ok_bind]
  refine Returns.bind (Q := IsMap) (reduce_list _ IsMap _ (fun x a holds => ?_) _ _ mapped) fun t' mapped' => ?_
  · obtain ⟨A, rfl⟩ := holds
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-rebuild_client_table/1-fun-1-/2».pure]
    unfold «-rebuild_client_table/1-fun-1-/2»
    exact record_request_map A _
  obtain ⟨T', rfl⟩ := mapped'
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  exact update_table_base T' base

open Elixir.Vsr.Replica in
theorem replace_log_base {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) (L' : List Term) :
    Returns (Base · L' O C) («replace_log/2» v (Term.list L')) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «replace_log/2»
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (update_log_base L' base) fun _ base => ?_
  obtain ⟨_, rfl⟩ := base.map
  exact update_other_base _ base

open Elixir.Vsr.Replica in
theorem install_new_state_weak (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) {ns : Term} {pre after : List Term}
    (opn : Bound "op_number" ns (.integer ((pre ++ after).length : Int)))
    (logged : Bound "log" ns (Term.list after)) (nonneg : 0 ≤ C) (le : C ≤ ((pre ++ after).length : Int)) :
    Returns Weak («install_new_state/3» (disp (depth + 2)) v ns (Term.list pre)) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «install_new_state/3»
  simp only [opn, logged, Except.pure_eq_ok, Except.ok_bind]
  read
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := (Base · L ((pre ++ after).length : Int) (.integer C))) ?_ fun _ base => ?_
  · upd update_op_base _ base
    upd_other
    exact update_other_base _ base (by decide)
  simp only [append_lists, Except.ok_bind]
  refine Returns.bind (replace_log_base base _) fun _ base => ?_
  refine Returns.bind (rebuild_client_table_base _ base nonneg) fun _ base => ?_
  obtain ⟨_, rfl⟩ := base.map
  read
  refine Returns.bind (apply_commit_number_weak depth base (by rw [Erlang.erlang.«=</2_integers», if_pos le]) _)
    fun _ weak => ?_
  refine Returns.bind (Weak.lift weak fun b => reset_timer_base _ b) fun _ weak => ?_
  exact Weak.lift weak fun b => send_prepare_ok_base _ b

open Elixir.Vsr.Replica in
theorem new_state_impl_weak (depth : Nat) {v : Term} (holds : Rep v) {ns : Term} {k : Int} {after : List Term}
    (opn : Bound "op_number" ns (.integer k)) (logged : Bound "log" ns (Term.list after)) :
    Returns Weak («new_state_impl/2» (disp (depth + 2)) ns v) := by
  obtain ⟨L, O, C, base, good⟩ := holds
  have weak := Weak.of_base_good base good
  obtain ⟨length, nonneg, le⟩ := good
  obtain ⟨entries, rfl⟩ := base.map
  unfold «new_state_impl/2»
  dsimp only
  split
  · simp only [opn, logged, base.op, base.commit, base.log, Except.pure_eq_ok, Except.ok_bind,
      Erlang.erlang.«length/1_list», Erlang.erlang.«-/2_integers», Erlang.erlang.«==/2_integers»]
    read; read
    refine Returns.bind (Q := fun _ => True) (orElse_total _ (by total) (by total)) fun _ _ => ?_
    split
    · simpa using weak
    · read
      refine Returns.bind (andAlso_returns _ (by total) (by simp)) fun r normal => ?_
      split
      · obtain ⟨-, same⟩ := normal rfl
        have hk : k = ((L ++ after).length : Int) := by
          split at same <;> simp_all; omega
        subst hk
        exact install_new_state_weak depth base opn logged nonneg (by simp; omega)
      · read
        refine Returns.bind (andAlso_returns _ (by total) (by simp)) fun r change => ?_
        split
        · obtain ⟨-, same⟩ := change rfl
          rw [take_eq _ L C nonneg]
          simp only [Except.ok_bind]
          have taken : ((L.take C.toNat).length : Int) = C := by simp; omega
          have hk : k = ((L.take C.toNat ++ after).length : Int) := by
            split at same <;> simp_all; omega
          subst hk
          exact install_new_state_weak depth base opn logged nonneg (by simp; omega)
        · simpa using weak
        · simp
      · simp
    · simp
  · simp

open Elixir.Vsr.Replica in
theorem get_state_impl_base (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (event : Term) :
    Returns (Base · L O C) («get_state_impl/2» (disp depth) event v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «get_state_impl/2»
  dsimp only
  split
  · read
    refine Returns.bind (Q := fun _ => True) (andAlso_total _ (andAlso_total _
      (andAlso_total _ (by total) (by read; read; total)) (by read; read; total)) (by read; read; total))
      fun _ _ => ?_
    split
    · simpa using base
    · simp only [base.log, Except.pure_eq_ok, Except.ok_bind]
      read
      tbind
      refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
      · unfold «log_entries_from/2»
        simp only [Except.pure_eq_ok, Except.ok_bind]
        refine (filter _ _ (fun x => ?_) L).mono fun _ _ => trivial
        simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-log_entries_from/2-fun-0-/1».pure]
        unfold «-log_entries_from/2-fun-0-/2»
        read
        total
      read; read; read; read; read
      exact send_to_base base _ _
    · simp
  · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
