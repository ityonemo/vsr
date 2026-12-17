module

public import Counters.Handlers

@[expose] public section

/-! Executing committed operations keeps a replica's facts. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

/-- A map. -/
def IsMap (v : Term) : Prop := ∃ T, v = .map T

/-- Brute force over a computation of field reads, map lookups and guards. -/
macro "crunch" : tactic => `(tactic| (
  repeat' (split <;> try simp only [Except.pure_eq_ok, Except.ok_bind, Except.error_bind, Returns_ok,
    Returns_error, Returns_pure, Erlang.elixir_erl_pass.«no_parens_remote/2», Except.guard_ok,
    Except.tryWith_ok, Erlang.maps.«find/2», Erlang.erlang.«map_get/2», Erlang.erlang.«is_map/1»,
    Erlang.maps.«put/3», Erlang.erlang.«>/2», Erlang.erlang.«>=/2», Erlang.maps.«update/3»,
    Erlang.erlang.«==/2», Erlang.erlang.«/=/2», Erlang.erlang.«</2», Erlang.erlang.«=</2»,
    Erlang.erlang.«=:=/2», Term.true, Erlang.erlang.«max/2»])
  all_goals first | (simp_all [IsMap]; done) | (simp_all [IsMap, Except.tryWith]; done) | skip))

open Elixir.Vsr.Replica in
theorem record_result_map (T : List (Term × Term)) (entry result : Term) :
    Returns IsMap («record_result/3» (.map T) entry result) := by
  unfold «record_result/3»
  dsimp only
  crunch

open Elixir.Vsr.Replica in
theorem record_request_map (T : List (Term × Term)) (entry : Term) :
    Returns IsMap («record_request/2» (.map T) entry) := by
  unfold «record_request/2»
  dsimp only
  crunch

theorem handle_commit_total (op state : Term) : Total (Elixir.Vsr.LawKv.«handle_commit/2» op state) := by
  unfold Elixir.Vsr.LawKv.«handle_commit/2» Elixir.Vsr.LawKv.«apply_operation/2»
  dsimp only
  crunch

theorem resolve_handle_commit (depth : Nat) :
    (disp depth).resolve (.atom "Elixir.Vsr.LawKv") (.atom "handle_commit") 2 =
      some (.function true "Elixir.Vsr.LawKv" "handle_commit" 2 #[]) := by
  have found : (Dispatcher.find Erlang.program.fun_table "Elixir.Vsr.LawKv" "handle_commit" 2).isSome = true := by
    decide
  cases depth <;> simp only [disp, Dispatcher.ofTable, Dispatcher.step, Dispatcher.named, found, ite_true]

theorem apply_handle_commit (depth : Nat) (op inner : Term) :
    Erlang.erlang.«apply/3» (m := Except Exception) (disp depth) (.atom "Elixir.Vsr.LawKv") (.atom "handle_commit")
      (Term.list [op, inner]) = Elixir.Vsr.LawKv.«handle_commit/2» op inner := by
  unfold Erlang.erlang.«apply/3»
  rw [Term.properList?_list]
  simp only [List.length_cons, List.length_nil, Nat.zero_add, Nat.reduceAdd, resolve_handle_commit, dispatch_except]
  rw [show [op, inner].toArray = #[op, inner] from rfl, disp, Erlang.program.«Elixir.Vsr.LawKv:handle_commit/2».pure]
  rfl

open Elixir.Vsr.Replica in
theorem execute_fun_total (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (entry inner : Term) :
    Total («-execute/3-fun-0-/3» (disp depth) v entry inner) := by
  unfold «-execute/3-fun-0-/3»
  dsimp only
  simp only [base.module, Except.pure_eq_ok, Except.ok_bind]
  read
  rw [apply_handle_commit]
  exact handle_commit_total _ _

open Elixir.Vsr.Replica in
theorem execute_total (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (entry inner : Term) :
    Total («execute/3» (disp (depth + 1)) v entry inner) := by
  unfold «execute/3»
  simp only [Except.pure_eq_ok, Except.ok_bind, disp, Erlang.program.«Elixir.Vsr.Replica:-execute/3-fun-0-/0».pure]
  refine Returns.bind (execute_fun_total depth base entry inner) fun _ _ => ?_
  split <;> simp

open Elixir.Vsr.Replica in
theorem emit_replies_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (executed : List Term) (depth : Nat) (dispatcher : d = disp depth) :
    Returns (Base · L O C) («emit_replies/2» d v (Term.list executed)) := by
  subst dispatcher
  unfold «emit_replies/2»
  simp only [Except.pure_eq_ok, Except.ok_bind]
  refine reduce_list _ (Base · L O C) _ (fun x a holds => ?_) executed v base
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-emit_replies/2-fun-0-/2».pure]
  unfold «-emit_replies/2-fun-0-/2»
  split
  · read
    read
    unfold «emit_reply/4»
    obtain ⟨_, rfl⟩ := holds.map
    read
    exact emit_base holds _
  · simp

/-- What `apply_committed_operations/3` returns: the replica, its commit-number
unchanged or the one it is given. -/
def Committed (L : List Term) (O : Int) (C n : Term) (v : Term) : Prop :=
  ∃ c, Base v L O c ∧ (c = C ∨ c = n)

open Elixir.Vsr.Replica in
theorem apply_committed_base (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (n reply : Term) :
    Returns (Committed L O C n) («apply_committed_operations/3» (disp (depth + 2)) v n reply) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «apply_committed_operations/3»
  dsimp only
  refine guard_returns ?_ ?_ ?_
  · exact tryWith_total (Returns.bind (map_get_total _ _) fun _ _ => by total) (fun _ => by simp)
      (fun _ _ => by simp)
  · simpa using ⟨_, base, Or.inl rfl⟩
  · simp only [base.log, base.commit, Except.pure_eq_ok, Except.ok_bind]
    tbind
    refine Returns.bind (Q := IsList) ?_ fun entries' listed => ?_
    · unfold «log_entries_range/3»
      simp only [Except.pure_eq_ok, Except.ok_bind]
      refine filter _ _ (fun x => ?_) L
      simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-log_entries_range/3-fun-0-/1».pure]
      unfold «-log_entries_range/3-fun-0-/3»
      read
      exact andAlso_total _ (by total) (by read_only; total)
    obtain ⟨l, rfl⟩ := listed
    read
    refine Returns.bind (map_reduce _ _ (fun x a => ?_) l _) fun r paired => ?_
    · simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-0-/2».pure]
      unfold «-apply_committed_operations/3-fun-0-/3»
      exact execute_total depth base x a
    obtain ⟨executed, inner, rfl⟩ := paired
    simp only [table, Except.pure_eq_ok, Except.ok_bind]
    refine Returns.bind (Q := IsMap) (reduce_list _ IsMap _ (fun x a holds => ?_) executed _ ⟨T, rfl⟩)
      fun t mapped => ?_
    · obtain ⟨A, rfl⟩ := holds
      simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-1-/2».pure]
      unfold «-apply_committed_operations/3-fun-1-/2»
      split
      · exact record_result_map A _ _
      · simp
    obtain ⟨T', rfl⟩ := mapped
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    refine Returns.bind (Q := (Base · L O n)) ?_ fun replica' base' => ?_
    · upd update_commit_base n base
      upd_other
      exact update_table_base T' base
    refine Returns.bind (Q := fun _ => True) (andAlso_total _ (by simp) (primary?_total _ base)) fun _ _ => ?_
    try simp only [Except.guard_ok]
    split
    · simpa using ⟨n, base', Or.inr rfl⟩
    · refine Returns.bind (emit_persist_base base') fun _ base'' => ?_
      exact (emit_replies_base _ base'' executed _ rfl).mono fun _ b => ⟨n, b, Or.inr rfl⟩

/-- A replica whose op-number is its log's length and whose commit-number is
at most that in Erlang's term order. -/
def Weak (v : Term) : Prop :=
  ∃ L c, Base v L L.length c ∧ Erlang.erlang.«=</2» c (.integer L.length) = .ok Term.true

theorem Weak.final {v : Term} (holds : Weak v) : Final v := by
  obtain ⟨L, c, base, le⟩ := holds
  exact Final.of_base base rfl le

theorem Weak.of_rep {v : Term} (holds : Rep v) : Weak v := by
  obtain ⟨L, O, C, base, length, -, le⟩ := holds
  subst length
  exact ⟨L, _, base, by simp [le]⟩

open Elixir.Vsr.Replica in
theorem send_get_state_base {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (op target : Term) : Returns (Base · L O C) («send_get_state/3» v op target) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «send_get_state/3»
  dsimp only
  split
  · refine guard_returns (by simp [Erlang.erlang.«=:=/2»]) (by simpa using base) ?_
    read
    exact send_to_base base _ _
  · read; read
    exact send_to_base base _ _

open Elixir.Vsr.Replica in
theorem request_missing_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) : Returns (Base · L O C) («request_missing_operations/1» d v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «request_missing_operations/1»
  simp only [base.op, Except.pure_eq_ok, Except.ok_bind]
  exact Returns.bind (primary_total d base) fun _ _ => send_get_state_base base _ _

open Elixir.Vsr.Replica in
theorem start_state_transfer_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (view target : Term) :
    Returns (Base · L O C) («start_state_transfer/3» d v view target) := by
  unfold «start_state_transfer/3»
  refine Returns.bind (enter_view_base d base view) fun _ base => ?_
  obtain ⟨_, rfl⟩ := base.map
  simp only [base.commit, Except.pure_eq_ok, Except.ok_bind]
  exact send_get_state_base base _ _

open Elixir.Vsr.Replica in
theorem normal_message_view_total (view v : Term) : Total («normal_message_view/2» view v) := by
  unfold «normal_message_view/2»
  dsimp only
  crunch

open Elixir.Vsr.Replica in
theorem apply_commit_number_weak (depth : Nat) {v : Term} {L : List Term} {C : Term}
    (base : Base v L L.length C) (le : Erlang.erlang.«=</2» C (.integer L.length) = .ok Term.true) (n : Term) :
    Returns Weak («apply_commit_number/2» (disp (depth + 2)) v n) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «apply_commit_number/2»
  simp only [base.commit, base.op, Except.pure_eq_ok, Except.ok_bind]
  cases committed : Erlang.erlang.«=</2» n C with
  | error e => simp [Erlang.erlang.«=</2»] at committed
  | ok b =>
    simp only [Except.ok_bind]
    split
    · simpa using ⟨L, C, base, le⟩
    · cases beyond : Erlang.erlang.«>/2» n (.integer L.length) with
      | error e => simp [Erlang.erlang.«>/2»] at beyond
      | ok b' =>
        simp only [Except.ok_bind]
        split
        · exact (request_missing_base _ base).mono fun _ b => ⟨L, C, b, le⟩
        · cases within : Erlang.erlang.«=</2» n (.integer L.length) with
          | error e => simp [Erlang.erlang.«=</2»] at within
          | ok b'' =>
            simp only [Except.ok_bind]
            split
            · unfold «apply_committed_operations/2»
              refine (apply_committed_base depth base n _).mono fun _ ⟨c, b, which⟩ => ?_
              rcases which with rfl | rfl
              · exact ⟨L, _, b, le⟩
              · exact ⟨L, _, b, within⟩
            · simp
            · simp
        · simp
    · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
