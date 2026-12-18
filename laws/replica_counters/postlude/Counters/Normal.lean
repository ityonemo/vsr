module

public import Counters.Commit

@[expose] public section

/-! Normal operation keeps a replica's counters: COMMIT, PREPARE. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

theorem Weak.of_base_good {v : Term} {L : List Term} {O C : Int} (base : Base v L O (.integer C))
    (good : Good L O C) : Weak v := Weak.of_rep ⟨L, O, C, base, good⟩

/-- A step over a computation that keeps `Base` keeps `Weak`. -/
theorem Weak.lift {c : Term → Except Exception Term} {v : Term} (holds : Weak v)
    (keeps : ∀ {L O C}, Base v L O C → Returns (Base · L O C) (c v)) : Returns Weak (c v) := by
  obtain ⟨L, C, base, le⟩ := holds
  exact (keeps base).mono fun _ b => ⟨L, C, b, le⟩

open Elixir.Vsr.Replica in
theorem send_prepare_ok_base (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) : Returns (Base · L O C) («send_prepare_ok/1» d v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «send_prepare_ok/1»
  refine Returns.bind (primary?_total d base) fun _ _ => ?_
  simp only [Except.guard_ok]
  split
  · refine Returns.bind (primary_total d base) fun _ _ => ?_
    read; read; read
    exact send_to_base base _ _
  · simpa using base

open Elixir.Vsr.Replica in
theorem commit_impl_weak (depth : Nat) {v : Term} (holds : Rep v) (event : Term) :
    Returns Weak («commit_impl/2» (disp (depth + 2)) event v) := by
  obtain ⟨L, O, C, base, good⟩ := holds
  obtain ⟨entries, rfl⟩ := base.map
  unfold «commit_impl/2»
  dsimp only
  split
  · read
    refine Returns.bind (normal_message_view_total _ _) fun _ _ => ?_
    split
    · simpa using Weak.of_base_good base good
    · read; read
      refine Returns.bind (primary_for_view_total _ base _) fun _ _ => ?_
      exact (start_state_transfer_base _ base _ _).mono fun _ b => Weak.of_base_good b good
    · refine Returns.bind (reset_timer_base _ base) fun _ base => ?_
      refine Returns.bind (primary?_total _ base) fun _ _ => ?_
      simp only [Except.guard_ok]
      split
      · read
        obtain ⟨length, -, le⟩ := good
        subst length
        exact apply_commit_number_weak depth base (by simp [le]) _
      · simpa using Weak.of_base_good base good
    · simp
  · simp

theorem append_list (L : List Term) (x : Term) :
    Erlang.erlang.«++/2» (Term.list L) (Term.list [x]) = .ok (Term.list (L ++ [x])) := by
  rw [Erlang.erlang.«++/2_list»]
  congr 1
  induction L with
  | nil => rfl
  | cons y ys ih => simp only [List.foldr_cons, List.cons_append, ih]

theorem concat_total (a b : Term) : Total (Erlang.erlang.«++/2» a b) := by
  induction a with
  | nil => simp [Erlang.erlang.«++/2»]
  | cons head tail _ ih =>
    unfold Erlang.erlang.«++/2»
    exact Returns.bind ih fun _ _ => by simp
  | _ => simp [Erlang.erlang.«++/2»]

open Elixir.Vsr.Replica in
theorem pending_append_total (w e : Term) : Total («pending_append/2» w e) := by
  unfold «pending_append/2»
  split
  · simp
  · exact Returns.bind (concat_total _ _) fun _ _ => by simp
  · exact Returns.bind (concat_total _ _) fun _ _ => by simp
  · simp

open Elixir.Vsr.Replica in
theorem append_log_entry_base {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) {entry : Term} {k : Int} (opn : Bound "op_number" entry (.integer k)) :
    Returns (Base · (L ++ [entry]) k C) («append_log_entry/2» v entry) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «append_log_entry/2»
  simp only [base.log, opn, table, Except.pure_eq_ok, Except.ok_bind]
  rw [append_list]
  simp only [Except.ok_bind]
  refine Returns.bind (record_request_map T entry) fun t mapped => ?_
  obtain ⟨T', rfl⟩ := mapped
  read
  refine Returns.bind (pending_append_total _ _) fun _ _ => ?_
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  upd update_log_base (L ++ [entry]) base
  upd update_op_base k base
  upd update_table_base T' base
  exact update_other_base _ base

theorem apply_commit_after_append (depth : Nat) {v e : Term} {L : List Term} {O C : Int}
    (base : Base v (L ++ [e]) (O + 1) (.integer C)) (good : Good L O C) (n : Term) :
    Returns Weak (Elixir.Vsr.Replica.«apply_commit_number/2» (disp (depth + 2)) v n) := by
  obtain ⟨length, nonneg, le⟩ := good
  have grown : O + 1 = ((L ++ [e]).length : Int) := by simp; omega
  rw [grown] at base
  have below : C ≤ ((L ++ [e]).length : Int) := by simp; omega
  exact apply_commit_number_weak depth base (by rw [Erlang.erlang.«=</2_integers», if_pos below]) _

open Elixir.Vsr.Replica in
theorem accept_prepare_weak (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) (good : Good L O C) {p : Term} {k : Int}
    (opn : Bound "op_number" p (.integer k)) :
    Returns Weak («accept_prepare/2» (disp (depth + 2)) v p) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «accept_prepare/2»
  refine Returns.bind (primary?_total _ base) fun _ _ => ?_
  split
  · refine guard_returns (andAlso_total _ (by total) (by total)) (by simpa using Weak.of_base_good base good) ?_
    simp only [base.op, opn, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«=</2_integers»,
      Erlang.erlang.«>/2_integers», Erlang.erlang.«+/2_integers», Erlang.erlang.«==/2_integers»]
    by_cases stale : k ≤ O
    · simpa [stale] using Weak.of_base_good base good
    by_cases ahead : O + 1 < k
    · simp only [stale, ahead, if_true, if_false]
      exact Weak.lift (Weak.of_base_good base good) fun b => request_missing_base _ b
    have next : k = O + 1 := by omega
    subst next
    simp only [stale, ahead, eq_self_iff_true, if_true, if_false]
    read; read; read; read
    refine Returns.bind (append_log_entry_base base (k := O + 1) (by rfl)) fun _ base => ?_
    obtain ⟨_, rfl⟩ := base.map
    read
    refine Returns.bind (Q := Weak) ?_ fun _ weak => Weak.lift weak fun b => send_prepare_ok_base _ b
    exact apply_commit_after_append depth base good _

open Elixir.Vsr.Replica in
theorem prepare_impl_weak (depth : Nat) {v : Term} (holds : Rep v) {p : Term} {k : Int}
    (opn : Bound "op_number" p (.integer k)) :
    Returns Weak («prepare_impl/2» (disp (depth + 2)) p v) := by
  obtain ⟨L, O, C, base, good⟩ := holds
  obtain ⟨entries, rfl⟩ := base.map
  unfold «prepare_impl/2»
  dsimp only
  split
  · read
    refine Returns.bind (normal_message_view_total _ _) fun _ _ => ?_
    split
    · simpa using Weak.of_base_good base good
    · read; read
      refine Returns.bind (primary_for_view_total _ base _) fun _ _ => ?_
      exact (start_state_transfer_base _ base _ _).mono fun _ b => Weak.of_base_good b good
    · refine Returns.bind (reset_timer_base _ base) fun _ base => ?_
      exact accept_prepare_weak depth base good opn
    · simp
  · simp

/-- A term at most `O` in Erlang's term order. -/
def AtMost (O : Int) (x : Term) : Prop := Erlang.erlang.«=</2» x (.integer O) = .ok Term.true

theorem min_at_most (x : Term) (O : Int) : Returns (AtMost O) (Erlang.erlang.«min/2» x (.integer O)) := by
  unfold Erlang.erlang.«min/2»
  rw [Returns_ok]
  split
  · rename_i le
    simp only [AtMost, Erlang.erlang.«=</2», le, if_true]
  · simp only [AtMost, Erlang.erlang.«=</2_integers», Int.le_refl, if_true]

open Elixir.Vsr.Replica in
theorem prepared_by_at_most (d : Dispatcher) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (nonneg : 0 ≤ O) (m : Int) (positive : 0 ≤ m) :
    Returns (AtMost O) («prepared_by/2» d v (.integer m)) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «prepared_by/2»
  split
  · simp only [base.op, Except.pure_eq_ok, Returns_ok, AtMost, Erlang.erlang.«=</2_integers», Int.le_refl, if_true]
  · rename_i zero
    have one : 1 ≤ m := by
      rcases Int.lt_or_eq_of_le positive with lt | rfl
      · omega
      · exact absurd rfl zero
    refine read_total _ _ _ (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback))
      fun po => ?_
    cases po with
    | map P =>
      obtain ⟨l, values⟩ := values_eq P
      obtain ⟨l', sorted⟩ := sort_desc d l
      simp only [values, sorted, Except.ok_bind, Erlang.erlang.«-/2_integers»]
      rw [drop_eq d l' (m - 1) (by omega)]
      simp only [Except.ok_bind]
      split
      · simp only [base.op, Except.pure_eq_ok, Except.ok_bind]
        exact min_at_most _ _
      · simp only [Except.pure_eq_ok, Returns_ok, AtMost, Erlang.erlang.«=</2_integers», nonneg, if_true]
      · simp
    | _ => simp [Erlang.maps.«values/1»]

open Elixir.Vsr.Replica in
theorem commit_prepared_final (depth : Nat) {v : Term} (holds : Rep v) :
    Returns Final («commit_prepared/1» (disp (depth + 2)) v) := by
  obtain ⟨L, O, C, base, good⟩ := holds
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨n, cluster, one⟩ := base.cluster
  obtain ⟨length, nonneg, le⟩ := good
  unfold «commit_prepared/1»
  simp only [cluster, base.commit, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«-/2_integers»]
  rw [Erlang.erlang.«div/2_nonneg» _ _ (by omega) (by decide)]
  simp only [Except.ok_bind]
  refine Returns.bind (prepared_by_at_most _ base (by omega) _ (by omega)) fun prepared atMost => ?_
  refine Returns.bind (Q := fun _ => True) (by total) fun _ _ => ?_
  split
  · exact Returns_ok.mpr (Final.of_good base ⟨length, nonneg, le⟩)
  · unfold «apply_committed_operations/2»
    refine Returns.bind (apply_committed_base depth base _ _) fun _ committed => ?_
    obtain ⟨c, base, which⟩ := committed
    obtain ⟨_, rfl⟩ := base.map
    read
    refine (broadcast_base _ base _).mono fun _ base => Final.of_base base length ?_
    rcases which with rfl | rfl
    · simp [le]
    · exact atMost
  · simp

theorem map_get_3_total (m k default : Term) : Total (Elixir.Map.«get/3» m k default) := by
  unfold Elixir.Map.«get/3»
  dsimp only
  crunch
  all_goals simp [Erlang.erlang.«error/2»]

open Elixir.Vsr.Replica in
theorem record_prepare_ok_base {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (ok : Term) : Returns (Base · L O C) («record_prepare_ok/2» v ok) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «record_prepare_ok/2»
  read; read
  refine Returns.bind (map_get_3_total _ _ _) fun _ _ => ?_
  read
  refine Returns.bind (Q := fun _ => True) (by simp [Erlang.erlang.«max/2»]) fun _ _ => ?_
  read; read
  simp only [Erlang.erlang.«is_map/1»]
  refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
  · split <;> crunch
    all_goals rw [Lynx.Except.guard_ok]
    all_goals simp [Erlang.maps.«put/3»]
  · simp only [Except.guard_ok]
    exact update_other_base _ base (by decide)

open Elixir.Vsr.Replica in
theorem prepare_ok_impl_final (depth : Nat) {v : Term} (holds : Rep v) (event : Term) :
    Returns Final («prepare_ok_impl/2» (disp (depth + 2)) event v) := by
  obtain ⟨L, O, C, base, good⟩ := holds
  obtain ⟨entries, rfl⟩ := base.map
  unfold «prepare_ok_impl/2»
  dsimp only
  split
  · read
    refine Returns.bind (normal_message_view_total _ _) fun _ _ => ?_
    split
    · simpa using Final.of_good base good
    · read; read
      exact (start_state_transfer_base _ base _ _).mono fun _ b => Final.of_good b good
    · refine Returns.bind (Q := fun _ => True)
        (andAlso_total _ (primary?_total _ base) (by read; read; total)) fun _ _ => ?_
      simp only [Except.guard_ok]
      split
      · simpa using Final.of_good base good
      · refine Returns.bind (record_prepare_ok_base base _) fun _ base => ?_
        exact commit_prepared_final depth ⟨L, O, C, base, good⟩
    · simp
  · simp

open Elixir.Vsr.Replica in
theorem process_new_request_final (depth : Nat) {v : Term} (holds : Rep v) (request : Term) :
    Returns Final («process_new_request/2» (disp (depth + 2)) request v) := by
  obtain ⟨L, O, C, base, good⟩ := holds
  obtain ⟨entries, rfl⟩ := base.map
  unfold «process_new_request/2»
  dsimp only
  split
  · simp only [base.op, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«+/2_integers»]
    read; read; read; read
    refine Returns.bind (append_log_entry_base base (k := O + 1) (by rfl)) fun _ base => ?_
    obtain ⟨_, rfl⟩ := base.map
    read; read; read; read; read; read
    refine Returns.bind (broadcast_base _ base _) fun _ base => ?_
    obtain ⟨length, nonneg, le⟩ := good
    exact commit_prepared_final depth ⟨_, _, C, base, by simp; omega, nonneg, by omega⟩
  · simp

open Elixir.Vsr.Replica in
theorem emit_reply_base {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C)
    (client number result : Term) : Returns (Base · L O C) («emit_reply/4» v client number result) := by
  obtain ⟨_, rfl⟩ := base.map
  unfold «emit_reply/4»
  read
  exact emit_base base _

/-- A tryWith-guarded comparison of a request's number returns. -/
macro "guarded" : tactic => `(tactic| exact tryWith_total
  (Returns.bind (map_get_total _ _) fun _ _ => by total) (fun _ => by simp) (fun _ _ => by simp))

open Elixir.Vsr.Replica in
theorem primary_request_final (depth : Nat) {v : Term} (holds : Rep v) (found request : Term) :
    Returns Final («primary_request/3» (disp (depth + 2)) found request v) := by
  have final := Final.of_rep holds
  obtain ⟨L, O, C, base, good⟩ := holds
  obtain ⟨entries, rfl⟩ := base.map
  unfold «primary_request/3»
  dsimp only
  repeat' (first
    | (simpa using final)
    | exact process_new_request_final depth ⟨L, O, C, base, good⟩ _
    | (refine guard_returns ?_ ?_ ?_; guarded)
    | (read; read; exact (emit_reply_base base _ _ _).mono fun _ b => Final.of_good b good)
    | split
    | simp; done)

open Elixir.Vsr.Replica in
theorem request_impl_final (depth : Nat) {v : Term} (holds : Rep v) (event : Term) :
    Returns Final («request_impl/2» (disp (depth + 2)) event v) := by
  have final := Final.of_rep holds
  obtain ⟨L, O, C, base, good⟩ := holds
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «request_impl/2»
  dsimp only
  split
  · refine Returns.bind (normal_primary?_total _ base) fun _ _ => ?_
    simp only [Except.guard_ok]
    split
    · simpa using final
    · read
      simp only [table, Except.pure_eq_ok, Except.ok_bind]
      refine Returns.bind (Q := fun _ => True) (by simp [Erlang.maps.«find/2»]; split <;> simp) fun _ _ => ?_
      exact primary_request_final depth ⟨L, O, C, base, good⟩ _ _
  · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
