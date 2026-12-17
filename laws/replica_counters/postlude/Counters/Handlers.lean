module

public import Counters.Step

@[expose] public section

/-! The handlers of `Vsr.Replica` keep a replica's counters. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

/-- Read a field a replica may not bind: continue with the value it binds, and
close the branch where it binds none, which raises `badkey` or `badmap`. -/
macro "read" : tactic =>
  `(tactic| (refine read_total _ _ _ (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback)) fun _ => ?_
             try simp only [Except.pure_eq_ok, Except.ok_bind]))

/-- Read a field that ends a computation: continue with the value it binds. -/
macro "read_only" : tactic => `(tactic| (split; rotate_left; fallback))

/-- The dispatcher of a law at the given depth. -/
abbrev disp (depth : Nat) : Dispatcher := Dispatcher.ofTable Erlang.program.fun_table depth

open Elixir.Vsr.Replica in
theorem heartbeat_tick_base (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) : Returns (Base · L O C) («heartbeat_tick_impl/1» (disp depth) v) := by
  unfold «heartbeat_tick_impl/1»
  refine Returns.bind (normal_primary?_total _ base) fun _ _ => ?_
  simp only [Except.guard_ok]
  split
  · simpa using base
  · read
    simp only [base.commit, Except.pure_eq_ok, Except.ok_bind]
    exact Returns.bind (broadcast_base depth base _) fun _ base' => emit_base base' _

/-- Close a goal that a builtin returns or raises. -/
macro "total" : tactic => `(tactic| first
  | exact length_total _ | exact minus_total _ _ | exact plus_total _ _ | exact div_total _ _
  | exact not_total _
  | (simp only [Erlang.erlang.«==/2», Erlang.erlang.«/=/2», Erlang.erlang.«>=/2», Erlang.erlang.«>/2»,
      Erlang.erlang.«</2», Erlang.erlang.«=</2», Erlang.erlang.«is_map/1», Returns_ok]))

/-- Step over a builtin that returns or raises, forgetting what it returns. -/
macro "tbind" : tactic => `(tactic| refine Returns.bind (Q := fun _ => True) (by total) fun _ _ => ?_)

open Elixir.Vsr.Replica in
theorem maybe_send_do_view_change_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) : Returns (Base · L O C) («maybe_send_do_view_change/1» d v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «maybe_send_do_view_change/1»
  dsimp only
  read
  tbind
  read
  tbind
  tbind
  refine Returns.bind (Q := fun _ => True) (andAlso_total _ (by total) (by read_only; exact not_total _)) fun _ _ => ?_
  split
  · simpa using base
  · read
    refine Returns.bind (primary_for_view_total d base _) fun _ _ => ?_
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    rcases update_cases (.atom "do_view_change_sent") (.atom "true") entries with updated | ⟨e, raised, ne⟩
    · simp only [updated, Except.ok_bind]
      read; read; read; read; read; read
      exact send_to_base (base.put (s := "do_view_change_sent")) _ _
    · simp [raised, ne]
  · simp

set_option hygiene false in
/-- Step over a struct update `lemma`, keeping the replica's facts as `base`. -/
macro "upd " lemma:term : tactic =>
  `(tactic| (refine Returns.bind ($lemma) fun _ base => ?_; obtain ⟨_, rfl⟩ := base.map))

set_option hygiene false in
/-- Step over the update of a key `Base` does not follow, keeping the replica's facts as `base`. -/
macro "upd_other" : tactic =>
  `(tactic| (refine Returns.bind (update_other_base _ base ?other) fun _ base => ?_
             case other => decide
             obtain ⟨_, rfl⟩ := base.map))

open Elixir.Vsr.Replica in
theorem enter_view_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (view : Term) : Returns (Base · L O C) («enter_view/2» d v view) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «enter_view/2»
  dsimp only
  read
  refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
  · simp only [Erlang.erlang.«==/2», Except.ok_bind]
    split
    · read_only
    · read_only
    · simp
  · simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    refine Returns.bind (Q := (Base · L O C)) ?_ fun _ base' => reset_timer_base d base'
    upd_other
    upd_other
    upd_other
    upd_other
    upd update_votes_base [] base
    upd update_dvcs_base [] base
    exact update_other_base _ base

open Elixir.Vsr.Replica in
theorem start_view_change_base (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (view : Term) :
    Returns (Base · L O C) («start_view_change/2» (disp depth) v view) := by
  unfold «start_view_change/2»
  refine Returns.bind (enter_view_base _ base view) fun _ base => ?_
  obtain ⟨_, rfl⟩ := base.map
  dsimp only
  read
  exact Returns.bind (broadcast_base depth base _) fun _ base => maybe_send_do_view_change_base _ base

open Elixir.Vsr.Replica in
theorem count_start_view_change_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (sender : Term) :
    Returns (Base · L O C) («count_start_view_change/2» d v sender) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨S, votes⟩ := base.votes
  unfold «count_start_view_change/2»
  dsimp only
  read
  refine Returns.bind (Q := fun _ => True) (orElse_total _ (by total) ?_) fun _ _ => ?_
  · simp only [votes, Except.pure_eq_ok, Except.ok_bind]
    exact member_total _ _ _
  · refine Returns.bind (Q := IsList) ?_ fun _ listed => ?_
    · simp only [Except.guard_ok]
      split
      · simp only [votes, Except.pure_eq_ok, Except.ok_bind, Returns_pure]
        exact (Returns_ok).2 ⟨_ :: S, rfl⟩
      · simp only [votes, Except.pure_eq_ok, Except.ok_bind, Returns_pure]
        exact (Returns_ok).2 ⟨S, rfl⟩
    · obtain ⟨S', rfl⟩ := listed
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
      exact Returns.bind (update_votes_base S' base) fun _ base => maybe_send_do_view_change_base d base

open Elixir.Vsr.Replica in
theorem primary_inactivity_timeout_base (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) :
    Returns (Base · L O C) («primary_inactivity_timeout_impl/1» (disp depth) v) := by
  unfold «primary_inactivity_timeout_impl/1»
  refine Returns.bind (normal_primary?_total _ base) fun _ _ => ?_
  simp only [Except.guard_ok]
  split
  · read
    tbind
    exact start_view_change_base depth base _
  · simpa using base

open Elixir.Vsr.Replica in
theorem start_view_change_impl_base (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (event : Term) :
    Returns (Base · L O C) («start_view_change_impl/2» (disp depth) event v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «start_view_change_impl/2»
  dsimp only
  split
  · read
    read
    tbind
    split
    · read
      refine Returns.bind (start_view_change_base depth base _) fun _ base => ?_
      read
      exact count_start_view_change_base _ base _
    · read
      read
      refine Returns.bind (Q := fun _ => True) (andAlso_total _ (by total) (by read; total)) fun _ _ => ?_
      split
      · read
        exact count_start_view_change_base _ base _
      · simpa using base
      · simp
    · simp
  · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
