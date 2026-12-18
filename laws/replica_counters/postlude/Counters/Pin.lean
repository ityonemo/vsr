module

public import Counters.Handlers

@[expose] public section

/-! Steps that keep a key `Base` does not follow, such as `node_id`. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

theorem Returns.and {P Q : Term → Prop} {c : Except Exception Term} (left : Returns P c) (right : Returns Q c) :
    Returns (fun v => P v ∧ Q v) c := by
  cases c with
  | ok v => simp only [Returns_ok] at *; exact ⟨left, right⟩
  | error e => simpa using left

theorem bound_update {k s : String} {x y : Term} {entries : List (Term × Term)}
    (holds : Bound k (.map entries) x) (other : s ≠ k := by decide) :
    Returns (Bound k · x) (Erlang.maps.«update/3» (.atom s) y (.map entries)) := by
  rcases update_cases (.atom s) y entries with updated | ⟨e, raised, ne⟩
  · rw [updated, Returns_ok]; exact holds.put other
  · rw [raised, Returns_error]; exact ne

open Elixir.Vsr.Replica in
theorem emit_pin {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) {k : String} {x : Term}
    (holds : Bound k v x) (other : k ≠ "effects" := by decide) (m : Term) :
    Returns (Bound k · x) («emit/2» v m) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨E, effects⟩ := base.effects
  unfold «emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Returns_ok]
  exact holds.put (Ne.symm other)

/-- Both `Base` and a pinned key. -/
def BasePin (L : List Term) (O : Int) (C : Term) (k : String) (x : Term) (v : Term) : Prop :=
  Base v L O C ∧ Bound k v x

theorem emit_basepin {v : Term} {L : List Term} {O : Int} {C : Term} {k : String} {x : Term}
    (holds : BasePin L O C k x v) (other : k ≠ "effects") (m : Term) :
    Returns (BasePin L O C k x) (Elixir.Vsr.Replica.«emit/2» v m) :=
  (emit_base holds.1 m).and (emit_pin holds.1 holds.2 other m)

open Elixir.Vsr.Replica in
theorem emit_persist_basepin {v : Term} {L : List Term} {O : Int} {C : Term} {k : String} {x : Term}
    (holds : BasePin L O C k x v) (other : k ≠ "effects") (other' : k ≠ "log_write" := by decide) :
    Returns (BasePin L O C k x) («emit_persist/1» v) := by
  obtain ⟨entries, rfl⟩ := holds.1.map
  unfold «emit_persist/1»
  dsimp only
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := BasePin L O C k x)
    ((update_other_base _ holds.1).and (bound_update holds.2 (Ne.symm other'))) fun _ holds' => ?_
  refine Returns.bind (durable_total _) fun _ _ => ?_
  refine read_total _ _ _ (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback))
    fun _ => ?_
  exact emit_basepin holds' other _

open Elixir.Vsr.Replica in
theorem send_to_basepin {v : Term} {L : List Term} {O : Int} {C : Term} {k : String} {x : Term}
    (holds : BasePin L O C k x v) (other : k ≠ "effects") (node message : Term)
    (other' : k ≠ "log_write" := by decide) :
    Returns (BasePin L O C k x) («send_to/3» v node message) := by
  unfold «send_to/3»
  exact Returns.bind (emit_persist_basepin holds other other') fun _ holds' => emit_basepin holds' other _

open Elixir.Vsr.Replica in
theorem broadcast_basepin (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term} {k : String} {x : Term}
    (holds : BasePin L O C k x v) (other : k ≠ "effects") (message : Term)
    (other' : k ≠ "log_write" := by decide) :
    Returns (BasePin L O C k x) («broadcast/2» (Dispatcher.ofTable Erlang.program.fun_table depth) v message) := by
  obtain ⟨R, M, replicas, set⟩ := holds.1.replicas
  obtain ⟨keys, keys_eq⟩ := mapset_to_list (Dispatcher.ofTable Erlang.program.fun_table depth) set
  unfold «broadcast/2»
  simp only [replicas, Except.pure_eq_ok, Except.ok_bind, keys_eq]
  refine Returns.bind (emit_persist_basepin holds other other') fun v' holds' => ?_
  refine reduce_list _ (BasePin L O C k x) _ (fun y a held => ?_) keys v' holds'
  simp only [Erlang.program.«Elixir.Vsr.Replica:-broadcast/2-fun-0-/2».pure]
  exact emit_basepin held other _

open Elixir.Vsr.Replica in
theorem reset_timer_basepin (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term} {k : String}
    {x : Term} (holds : BasePin L O C k x v) (other : k ≠ "effects") :
    Returns (BasePin L O C k x) («reset_primary_inactivity_timer/1» d v) := by
  unfold «reset_primary_inactivity_timer/1»
  refine Returns.bind (normal_primary?_total d holds.1) fun _ _ => ?_
  simp only [Except.guard_ok]
  split <;> exact emit_basepin holds other _

theorem Bound.map {k : String} {v x : Term} (holds : Bound k v x) : ∃ entries, v = .map entries := by
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons holds
  exact ⟨entries, rfl⟩

set_option hygiene false in
/-- Step over a struct update of a key other than the pinned one. -/
macro "pin_upd" : tactic =>
  `(tactic| (refine Returns.bind (bound_update pinned) fun _ pinned => ?_; obtain ⟨_, rfl⟩ := pinned.map))

open Elixir.Vsr.Replica in
theorem enter_view_basepin (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term} {x : Term}
    (holds : BasePin L O C "node_id" x v) (view : Term) :
    Returns (BasePin L O C "node_id" x) («enter_view/2» d v view) := by
  obtain ⟨base, pinned⟩ := holds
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
    refine Returns.bind (Q := BasePin L O C "node_id" x) (Returns.and ?_ ?_) fun _ holds => reset_timer_basepin d holds (by decide)
    · upd_other
      upd_other
      upd_other
      upd_other
      upd update_votes_base [] base
      upd update_dvcs_base [] base
      exact update_other_base _ base
    · pin_upd; pin_upd; pin_upd; pin_upd; pin_upd; pin_upd
      exact bound_update pinned

open Elixir.Vsr.Replica in
theorem enter_view_empties (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (view : Term) :
    Returns (BasePin L O C "do_view_changes" (.map [])) («enter_view/2» d v view) := by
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
    refine Returns.bind (Q := BasePin L O C "do_view_changes" (.map [])) ?_
      fun _ holds => reset_timer_basepin d holds (by decide)
    upd_other
    upd_other
    upd_other
    upd_other
    upd update_votes_base [] base
    obtain ⟨D, dvcs⟩ := base.dvcs
    rw [update_bound dvcs]
    simp only [Except.ok_bind]
    have base' := base.put_dvcs []
    exact (update_other_base _ base').and (bound_update Bound.put_same)

open Elixir.Vsr.Replica in
theorem maybe_send_do_view_change_basepin (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    {k : String} {x : Term} (holds : BasePin L O C k x v) (effects : k ≠ "effects")
    (sent : "do_view_change_sent" ≠ k) (log_write : k ≠ "log_write" := by decide) :
    Returns (BasePin L O C k x) («maybe_send_do_view_change/1» d v) := by
  obtain ⟨base, pinned⟩ := holds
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
  · exact Returns_ok.mpr ⟨base, pinned⟩
  · read
    refine Returns.bind (primary_for_view_total d base _) fun _ _ => ?_
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    rcases update_cases (.atom "do_view_change_sent") (.atom "true") entries with updated | ⟨e, raised, ne⟩
    · simp only [updated, Except.ok_bind]
      read; read; read; read; read; read
      exact send_to_basepin ⟨base.put (s := "do_view_change_sent"), pinned.put sent⟩ effects _ _ log_write
    · simp [raised, ne]
  · simp

open Elixir.Vsr.Replica in
theorem start_view_change_basepin (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term} {x : Term}
    (holds : BasePin L O C "node_id" x v) (view : Term) :
    Returns (fun r => BasePin L O C "node_id" x r ∧ Bound "do_view_changes" r (.map []))
      («start_view_change/2» (disp depth) v view) := by
  unfold «start_view_change/2»
  refine Returns.bind ((enter_view_basepin _ holds view).and (enter_view_empties _ holds.1 view)) fun _ both => ?_
  obtain ⟨⟨base, node⟩, -, empty⟩ := both
  obtain ⟨_, rfl⟩ := base.map
  dsimp only
  read
  refine Returns.bind ((broadcast_basepin depth ⟨base, node⟩ (by decide) _).and
    (broadcast_basepin depth ⟨base, empty⟩ (by decide) _)) fun _ both => ?_
  obtain ⟨node', -, empty'⟩ := both
  refine ((maybe_send_do_view_change_basepin _ node' (by decide) (by decide)).and
    (maybe_send_do_view_change_basepin _ ⟨node'.1, empty'⟩ (by decide) (by decide))).mono fun _ both => ?_
  exact ⟨both.1, both.2.2⟩

end Elixir.Vsr.Laws.ReplicaCountersTest
