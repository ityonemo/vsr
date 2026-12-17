module

public import Counters.State

@[expose] public section

/-! View changes keep a replica's counters: START-VIEW, DO-VIEW-CHANGE. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

/-- The replica a new view starts from: log `L`, commit `C` at most `L`'s length,
then `apply_committed_operations` with a commit-number `n` also at most it. -/
theorem weak_of_committed {v : Term} {L : List Term} {C n : Int} (C_le : C ≤ (L.length : Int))
    (n_le : n ≤ (L.length : Int)) (committed : Committed L L.length (.integer C) (.integer n) v) : Weak v := by
  obtain ⟨c, base, which⟩ := committed
  rcases which with rfl | rfl
  · exact ⟨L, _, base, by rw [Erlang.erlang.«=</2_integers», if_pos C_le]⟩
  · exact ⟨L, _, base, by rw [Erlang.erlang.«=</2_integers», if_pos n_le]⟩

open Elixir.Vsr.Replica in
theorem start_view_impl_weak (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) (nonneg : 0 ≤ C) (weak : Weak v) {sv : Term} {SL : List Term} {n : Int}
    (logged : Bound "log" sv (Term.list SL)) (committed : Bound "commit_number" sv (.integer n))
    (n_le : n ≤ (SL.length : Int)) (C_le : C ≤ (SL.length : Int)) :
    Returns Weak («start_view_impl/2» (disp (depth + 2)) sv v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «start_view_impl/2»
  dsimp only
  split
  · read
    refine Returns.bind (primary_for_view_total _ base _) fun _ _ => ?_
    read
    refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
    · refine andAlso_total _ (by total) ?_
      read; read
      refine orElse_total _ (by total) ?_
      read; read
      refine andAlso_total _ (by total) ?_
      read
      total
    split
    · simpa using weak
    · simp only [logged, committed, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»]
      read; read
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
      refine Returns.bind (Q := (Base · L (SL.length : Int) (.integer C))) ?_ fun _ base => ?_
      · upd_other
        upd_other
        upd_other
        upd update_op_base _ base
        upd_other
        upd update_votes_base [] base
        exact update_dvcs_base [] base
      refine Returns.bind (replace_log_base base SL) fun _ base => ?_
      refine Returns.bind (rebuild_client_table_base _ base nonneg) fun _ base => ?_
      unfold «apply_committed_operations/2»
      refine Returns.bind (apply_committed_base depth base _ _) fun _ started => ?_
      have weak' := weak_of_committed C_le n_le started
      refine Returns.bind (Weak.lift weak' fun b => reset_timer_base _ b) fun _ weak'' => ?_
      obtain ⟨L', c, base', le'⟩ := id weak''
      obtain ⟨_, rfl⟩ := base'.map
      read; read
      refine Returns.bind (Q := fun _ => True) (by total) fun _ _ => ?_
      split
      · simpa using weak''
      · exact Weak.lift weak'' fun b => send_prepare_ok_base _ b
      · simp
    · simp
  · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
