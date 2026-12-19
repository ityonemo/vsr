module

public import Counters.Decode
public import Elixir.Vsr.Laws.ReplicaCountersTest
public import Erlang.program

@[expose] public section

/-! `restore/3` gives back what is on the disk: the law `restore_exact`. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

/-- `v'` binds every key `v` binds, other than the keys `ks`, to the same value. -/
def Keeps (ks : List String) (v v' : Term) : Prop :=
  ∀ k, k ∉ ks → ∀ x, Bound k v x → Bound k v' x

theorem Keeps.refl (ks : List String) (v : Term) : Keeps ks v v := fun _ _ _ h => h

open Elixir.Vsr.Replica in
/-- Without replies, `apply_committed_operations/3` from commit-number 0 sets
it to `n`, and changes nothing else but the state machine and the client
table. -/
theorem apply_committed_restore (depth : Nat) {v : Term} {L : List Term} {O : Int}
    (base : Base v L O (.integer 0)) (n : Int) (nonneg : 0 ≤ n) :
    Returns (fun v' => Base v' L O (.integer n) ∧ Keeps ["commit_number", "inner", "client_table"] v v')
      («apply_committed_operations/3» (disp (depth + 2)) v (.integer n) (.atom "false")) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «apply_committed_operations/3»
  dsimp only
  have commit := bound_iff.mp base.commit
  simp only [Erlang.erlang.«map_get/2», commit, Erlang.erlang.«=</2_integers», Except.ok_bind,
    Except.tryWith_ok, Except.pure_eq_ok]
  by_cases small : n ≤ 0
  · have : n = 0 := by omega
    subst this
    simp only [Int.le_refl, ↓reduceIte, Except.guard_ok, Term.true, Returns_ok]
    exact ⟨base, Keeps.refl _ _⟩
  · simp only [small, ↓reduceIte, Except.guard_ok, Term.false]
    simp only [base.log, base.commit, Except.pure_eq_ok, Except.ok_bind]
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
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound base.commit, Except.ok_bind]
    rcases update_cases (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries) with
      updated | ⟨e, raised, ne⟩
    · have table' : Bound "client_table"
          (.map (Term.mapPut (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries)))
          (.map T) := (table.put (by decide)).put (by decide)
      simp only [updated, Except.ok_bind, update_bound table', Except.andAlso]
      have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
      simp only [member, Returns_ok]
      refine ⟨((base.put_commit _).put (by decide)).put_table T', fun k hk x h => ?_⟩
      simp only [List.mem_cons, List.not_mem_nil, or_false, not_or] at hk
      exact ((h.put (Ne.symm hk.1)).put (Ne.symm hk.2.1)).put (Ne.symm hk.2.2)
    · simp only [raised, Except.error_bind, Except.ok_bind, Returns_error]
      exact ne

open Elixir.Vsr.Replica in
/-- Rebuilding the client table changes nothing else. -/
theorem rebuild_keeps (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) (nonneg : 0 ≤ C) :
    Returns (fun v' => Base v' L O (.integer C) ∧ Keeps ["client_table"] v v')
      («rebuild_client_table/1» (disp depth) v) := by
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
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound table, Returns_ok]
  refine ⟨base.put_table T', fun k hk x h => h.put ?_⟩
  simpa [eq_comm] using hk

/-- The durable state's fields (§8, correction). -/
def durableKeys : List String :=
  ["view_number", "status", "last_normal_view", "commit_number", "do_view_change_sent"]

/-- A replica restored from the log `l`, with the durable fields of `src`. -/
structure Restored (l : List Term) (src v : Term) : Prop where
  log : Bound "log" v (Term.list l)
  op : Bound "op_number" v (.integer l.length)
  fields : ∀ k ∈ durableKeys, ∀ x, Bound k src x → Bound k v x

open Elixir.Vsr.Laws.ReplicaProperties in
/-- `restore_exact?/3` holds of a restore that returns a restored replica or raises. -/
theorem exact_of_returns {d : Dispatcher} {replica durable src : Term} {l : List Term}
    (orelse : (durable = .atom "nil" ∧ src = replica) ∨
      (durable = src ∧ Term.isMember durable [.atom "false", .atom "nil"] = Term.false))
    (has : ∀ k ∈ durableKeys, ∃ x, Bound k src x)
    (returns : Returns (Restored l src) (Elixir.Vsr.Replica.«restore/3» d replica (Term.list l) durable)) :
    «restore_exact?/3» d replica (Term.list l) durable = .ok Term.true := by
  unfold «restore_exact?/3» «safe_restore/3»
  cases h : Elixir.Vsr.Replica.«restore/3» d replica (Term.list l) durable with
  | error e =>
    rw [h, Returns_error] at returns
    simp only [Except.error_bind]
    rw [Except.tryWith_error _ _ _ returns]
    rfl
  | ok v =>
    rw [h, Returns_ok] at returns
    simp only [Except.ok_bind, Except.pure_eq_ok, Except.tryWith_ok, returns.log, returns.op]
    have eq_self : ∀ x : Term, Erlang.erlang.«==/2» x x = .ok Term.true := by
      intro x; simp [Erlang.erlang.«==/2», Term.true]
    have picked : Except.guard (Except.ok (durable.isMember [Term.atom "false", Term.atom "nil"]))
        (fun _ => Except.ok replica) (fun _ => Except.ok durable) = .ok src := by
      rcases orelse with ⟨rfl, rfl⟩ | ⟨rfl, nonmember⟩
      · rfl
      · simp [nonmember, Except.guard_ok, Term.false]
    simp only [eq_self, Erlang.erlang.«length/1_list», Except.ok_bind, picked, Term.true]
    obtain ⟨vn, hvn⟩ := has "view_number" (by decide)
    obtain ⟨st, hst⟩ := has "status" (by decide)
    obtain ⟨ln, hln⟩ := has "last_normal_view" (by decide)
    obtain ⟨cn, hcn⟩ := has "commit_number" (by decide)
    obtain ⟨dv, hdv⟩ := has "do_view_change_sent" (by decide)
    have fvn := returns.fields _ (by decide) _ hvn
    have fst := returns.fields _ (by decide) _ hst
    have fln := returns.fields _ (by decide) _ hln
    have fcn := returns.fields _ (by decide) _ hcn
    have fdv := returns.fields _ (by decide) _ hdv
    unfold «same_durable?/2»
    simp only [hvn, hst, hln, hcn, hdv, fvn, fst, fln, fcn, fdv, Except.pure_eq_ok, Except.ok_bind, eq_self]
    rfl

theorem update_then {P : Term → Prop} {k y : Term} {es : List (Term × Term)}
    {f : Term → Except Exception Term} (next : Returns P (f (.map (Term.mapPut k y es)))) :
    Returns P (Erlang.maps.«update/3» k y (.map es) >>= f) := by
  rcases update_cases k y es with updated | ⟨e, raised, ne⟩
  · rw [updated]; exact next
  · simp only [raised, Except.error_bind, Returns_error]; exact ne

theorem update_returns {P : Term → Prop} {k y : Term} {es : List (Term × Term)}
    (holds : P (.map (Term.mapPut k y es))) : Returns P (Erlang.maps.«update/3» k y (.map es)) := by
  rcases update_cases k y es with updated | ⟨e, raised, ne⟩
  · rw [updated, Returns_ok]; exact holds
  · rw [raised, Returns_error]; exact ne

/-- Bind a key in a chain of map updates: the outermost one, or one below it. -/
macro "puts" : tactic =>
  `(tactic| (repeat (first | refine Bound.put ?_ (by decide) | exact Bound.put_same)) <;> assumption)

/-- What the restore law takes of a replica: `Base` but for its log and counters. -/
structure Pre (v : Term) : Prop where
  struct : Bound "__struct__" v (.atom "Elixir.Vsr.Replica")
  effects : Bound "effects" v .nil
  module : Bound "module" v (.atom "Elixir.Vsr.LawKv")
  cluster : ∃ n : Int, Bound "cluster_size" v (.integer n) ∧ 1 ≤ n
  votes : ∃ S, Bound "start_view_changes" v (Term.list S)
  table : ∃ T, Bound "client_table" v (.map T)
  replicas : ∃ R M, Bound "replicas" v R ∧
    Term.getMapKeys [.atom "__struct__", .atom "map"] R = [.atom "Elixir.MapSet", .map M]
  dvcs : ∃ D, Bound "do_view_changes" v (.map D)
  has : ∀ k ∈ durableKeys, ∃ x, Bound k v x

open Elixir.Vsr.Replica in
theorem restore_map (depth : Nat) {E D : List (Term × Term)} {l : List Term} {c : Int}
    (pre : Pre (.map E)) (commit : Bound "commit_number" (.map D) (.integer c)) (nonneg : 0 ≤ c)
    (has : ∀ k ∈ durableKeys, ∃ x, Bound k (.map D) x) :
    Returns (Restored l (.map D)) («restore/3» (disp (depth + 2)) (.map E) (Term.list l) (.map D)) := by
  obtain ⟨vn, hvn⟩ := has "view_number" (by decide)
  obtain ⟨st, hst⟩ := has "status" (by decide)
  obtain ⟨ln, hln⟩ := has "last_normal_view" (by decide)
  obtain ⟨dv, hdv⟩ := has "do_view_change_sent" (by decide)
  unfold «restore/3»
  simp only [hvn, hst, hln, hdv, commit, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»,
    Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := fun v => Base v l l.length (.integer 0) ∧
      ∀ k ∈ durableKeys, k ≠ "commit_number" → ∀ x, Bound k (.map D) x → Bound k v x) ?_
    fun v ⟨base, pins⟩ => ?_
  · obtain ⟨n, cluster, one⟩ := pre.cluster
    obtain ⟨S, votes⟩ := pre.votes
    obtain ⟨T, table⟩ := pre.table
    obtain ⟨R, M, replicas, set⟩ := pre.replicas
    obtain ⟨D0, dvcs⟩ := pre.dvcs
    have struct := pre.struct
    have effects := pre.effects
    have module := pre.module
    iterate 6 refine update_then ?_
    refine update_returns ⟨⟨?_, ?_, ?_, ?_, ⟨[], ?_⟩, ?_, ⟨n, ?_, one⟩, ⟨S, ?_⟩, ⟨T, ?_⟩, ⟨R, M, ?_, set⟩,
      ⟨D0, ?_⟩⟩, ?_⟩
    all_goals try puts
    intro k hk hne x hx
    simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
    rcases hk with rfl | rfl | rfl | rfl | rfl
    · obtain rfl : x = vn := (List.cons.inj (hx.symm.trans hvn)).1
      puts
    · obtain rfl : x = st := (List.cons.inj (hx.symm.trans hst)).1
      puts
    · obtain rfl : x = ln := (List.cons.inj (hx.symm.trans hln)).1
      puts
    · exact absurd rfl hne
    · obtain rfl : x = dv := (List.cons.inj (hx.symm.trans hdv)).1
      puts
  refine Returns.bind (apply_committed_restore depth base c nonneg) fun v1 ⟨base1, keeps1⟩ => ?_
  refine (rebuild_keeps (depth + 2) base1 nonneg).mono fun v2 ⟨base2, keeps2⟩ =>
    ⟨base2.log, base2.op, fun k hk x hx => ?_⟩
  by_cases same : k = "commit_number"
  · subst same
    obtain rfl : x = Term.integer c := (List.cons.inj (hx.symm.trans commit)).1
    exact base2.commit
  · simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
    refine keeps2 k ?_ x (keeps1 k ?_ x (pins k (by simp [durableKeys, hk]) same x hx)) <;>
      rcases hk with rfl | rfl | rfl | rfl | rfl <;> simp_all

open Elixir.Vsr.Replica in
theorem restore_nil (d : Dispatcher) {E : List (Term × Term)} (op : Bound "op_number" (.map E) (.integer 0)) :
    Returns (Restored [] (.map E)) («restore/3» d (.map E) (Term.list []) (.atom "nil")) := by
  unfold «restore/3»
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine update_returns ⟨Bound.put_same, op.put (by decide), fun k hk x hx => hx.put ?_⟩
  simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
  rcases hk with rfl | rfl | rfl | rfl | rfl <;> decide

open Elixir.Vsr.Laws.ReplicaProperties in
theorem decode_durable {e d O : Term} (holds : «durable?/3» e d O = .ok Term.true) :
    (e = .nil ∧ d = .atom "nil" ∧ O = .integer 0) ∨
      ∃ D c, d = .map D ∧ Bound "commit_number" (.map D) (.integer c) ∧ 0 ≤ c ∧
        ∀ k ∈ durableKeys, ∃ x, Bound k (.map D) x := by
  unfold «durable?/3» at holds
  split at holds
  · exact Or.inl ⟨rfl, rfl, rfl⟩
  · dsimp only at holds
    split at holds
    · rename_i cn dv ln st vn keys
      obtain ⟨D, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
      obtain ⟨int, nonneg⟩ := andAlso_true holds
      obtain ⟨c, rfl⟩ := is_integer_true int
      simp only [Erlang.erlang.«>=/2_integers», Except.ok.injEq, ite_eq_left_iff] at nonneg
      have no : Term.false ≠ Term.true := by simp [Term.true, Term.false]
      have nonneg' : 0 ≤ c := Classical.byContradiction fun h => no (nonneg h)
      have bound : ∀ k x, (Term.atom k, x) ∈ _ → Bound k (.map D) x := fun k x member =>
        bound_iff.mpr (found _ member)
      refine Or.inr ⟨D, c, rfl, bound _ _ (by simp), nonneg', fun k hk => ?_⟩
      simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
      rcases hk with rfl | rfl | rfl | rfl | rfl
      · exact ⟨vn, bound _ _ (by simp)⟩
      · exact ⟨st, bound _ _ (by simp)⟩
      · exact ⟨ln, bound _ _ (by simp)⟩
      · exact ⟨.integer c, bound _ _ (by simp)⟩
      · exact ⟨dv, bound _ _ (by simp)⟩
    · simp at holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem decode_restorable {r e d : Term} (holds : «restorable?/3» r e d = .ok Term.true) :
    ∃ E l O, r = .map E ∧ e = Term.list l ∧ Pre (.map E) ∧ Bound "op_number" (.map E) O ∧
      «durable?/3» e d O = .ok Term.true := by
  unfold «restorable?/3» at holds
  dsimp only at holds
  split at holds
  · rename_i ct cs cn dvs dvcs ln lg op rs svc st vn keys
    split at holds
    · rename_i set
      obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
      obtain ⟨E', hR, -, found'⟩ := Term.getMapKeys_eq_cons set
      obtain ⟨cond, body⟩ := guard_true holds (by simp)
      clear holds
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨len, hlen, cond⟩ := (Except.bind_eq_ok _ _ _).1 cond
      obtain ⟨l, hl, -⟩ := length_ok hlen
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨cluster_int, cond⟩ := andAlso_true cond
      obtain ⟨n, hn⟩ := is_integer_true cluster_int
      obtain ⟨one, cond⟩ := andAlso_true cond
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨len3, hlen3, cond⟩ := (Except.bind_eq_ok _ _ _).1 cond
      obtain ⟨S, hS, -⟩ := length_ok hlen3
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨table_map, cond⟩ := andAlso_true cond
      obtain ⟨T, hT⟩ := is_map_true table_map
      obtain ⟨set_map, dvcs_map⟩ := andAlso_true cond
      obtain ⟨M, hM⟩ := is_map_true set_map
      obtain ⟨D0, hD0⟩ := is_map_true dvcs_map
      subst hl hn hS hT hM hD0 hR
      simp only [Erlang.erlang.«>=/2_integers», Except.ok.injEq, ite_eq_left_iff] at one
      have no : Term.false ≠ Term.true := by simp [Term.true, Term.false]
      have one' : 1 ≤ n := Classical.byContradiction fun h => no (one h)
      have bound : ∀ k x, (Term.atom k, x) ∈ _ → Bound k (.map E) x := fun k x member =>
        bound_iff.mpr (found _ member)
      refine ⟨E, l, op, rfl, rfl, ⟨bound _ _ (by simp), bound _ _ (by simp), bound _ _ (by simp),
        ⟨n, bound _ _ (by simp), one'⟩, ⟨S, bound _ _ (by simp)⟩, ⟨T, bound _ _ (by simp)⟩,
        ⟨.map E', M, bound _ _ (by simp), set⟩, ⟨D0, bound _ _ (by simp)⟩, fun k hk => ?_⟩,
        bound _ _ (by simp), body⟩
      simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
      rcases hk with rfl | rfl | rfl | rfl | rfl
      · exact ⟨vn, bound _ _ (by simp)⟩
      · exact ⟨st, bound _ _ (by simp)⟩
      · exact ⟨ln, bound _ _ (by simp)⟩
      · exact ⟨cn, bound _ _ (by simp)⟩
      · exact ⟨dvs, bound _ _ (by simp)⟩
    · simp at holds
  · simp at holds

/-- The law `restore_exact`: restoring from what a disk can hold gives back
its log, an op-number that is the log's length, and its durable state, or the
replica's own when there is none; or raises. -/
theorem restore_law (replica entries durable : Term)
    (requires : «restore_exact:requires/3» replica entries durable = Except.ok Term.true) :
    ∃ bound : Nat, ∀ depth : Nat, bound ≤ depth →
      Lynx.apply «restore_exact:ensures/3» Erlang.program.fun_table depth replica entries durable =
        Except.ok Term.true := by
  obtain ⟨E, l, O, rfl, rfl, pre, op, dur⟩ := decode_restorable requires
  refine ⟨2, fun depth at_least => ?_⟩
  obtain ⟨k, rfl⟩ : ∃ k, depth = k + 2 := ⟨depth - 2, by omega⟩
  rcases decode_durable dur with ⟨empty, rfl, rfl⟩ | ⟨D, c, rfl, commit, nonneg, has⟩
  · obtain rfl : l = [] := by cases l <;> simp_all [Term.list]
    exact exact_of_returns (Or.inl ⟨rfl, rfl⟩) pre.has (restore_nil _ op)
  · exact exact_of_returns (Or.inr ⟨rfl, rfl⟩) has (restore_map k pre commit nonneg has)

end Elixir.Vsr.Laws.ReplicaCountersTest
