module

public import Refine.Table

@[expose] public section

/-! Changes to a replica that send nothing: they add only effects other than
sends, and keep the keys they do not name. Executing committed operations is
one, on the primary as on a backup. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- An effect other than a send. -/
def NotSend (x : Term) : Prop := ∀ to m, x ≠ .tuple #[.atom "send", to, m]

/-- `v'` is `v` with only the keys `ks` changed, and effects added that are
not sends. -/
def Quiet (ks : List String) (v v' : Term) : Prop :=
  Keeps ("effects" :: ks) v v' ∧
    ∀ L, Bound "effects" v (Term.list L) → ∃ X, Bound "effects" v' (Term.list (X ++ L)) ∧ ∀ x ∈ X, NotSend x

theorem Quiet.refl (ks : List String) (v : Term) : Quiet ks v v :=
  ⟨Keeps.refl _ _, fun _ h => ⟨[], h, by simp⟩⟩

theorem Quiet.trans {ks : List String} {u v w : Term} (a : Quiet ks u v) (b : Quiet ks v w) : Quiet ks u w := by
  refine ⟨fun k hk x h => b.1 k hk x (a.1 k hk x h), fun L h => ?_⟩
  obtain ⟨X, h1, n1⟩ := a.2 L h
  obtain ⟨Y, h2, n2⟩ := b.2 _ h1
  refine ⟨Y ++ X, by rw [List.append_assoc]; exact h2, fun x hx => ?_⟩
  rcases List.mem_append.mp hx with hx | hx
  · exact n2 x hx
  · exact n1 x hx

theorem Quiet.put {ks : List String} {k : String} {y : Term} {E : List (Term × Term)} (mem : k ∈ ks)
    (other : k ≠ "effects" := by decide) : Quiet ks (.map E) (.map (Term.mapPut (.atom k) y E)) := by
  refine ⟨fun k' hk x h => h.put fun eq => hk (List.mem_cons_of_mem _ (eq ▸ mem)), fun L h => ⟨[], h.put other, by simp⟩⟩

theorem list_inj' : ∀ {a b : List Term}, Term.list a = Term.list b → a = b := list_inj

theorem emit_quiet {ks : List String} {E : List (Term × Term)} {L : List Term}
    (effects : Bound "effects" (.map E) (Term.list L)) {x : Term} (quiet : NotSend x) :
    Quiet ks (.map E) (.map (Term.mapPut (.atom "effects") (Term.list (x :: L)) E)) := by
  refine ⟨fun k hk y h => h.put fun eq => hk (eq ▸ List.mem_cons_self), fun L' h => ⟨[x], ?_, by simpa using quiet⟩⟩
  rw [← list_inj (bound_unique effects h)]
  exact Bound.put_same

theorem SendsOk.quiet {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} :
    ∀ {X : List Term}, SendsOk ids L msgs → (∀ x ∈ X, NotSend x) → SendsOk ids (X ++ L) msgs
  | [], ok, _ => ok
  | x :: X, ok, quiet => (SendsOk.quiet ok fun y h => quiet y (List.mem_cons_of_mem _ h)).other
      (quiet x List.mem_cons_self)

/-- A replica reached from `v₀` quietly, changing only `ks`. -/
def QB (v₀ : Term) (L : List Term) (O : Int) (C : Term) (ks : List String) (v : Term) : Prop :=
  Base v L O C ∧ Quiet ks v₀ v

theorem emit_qb {v₀ v : Term} {L : List Term} {O : Int} {C : Term} {ks : List String}
    (holds : QB v₀ L O C ks v) {x : Term} (quiet : NotSend x) :
    Returns (QB v₀ L O C ks) (Elixir.Vsr.Replica.«emit/2» v x) := by
  obtain ⟨base, q⟩ := holds
  obtain ⟨E, rfl⟩ := base.map
  obtain ⟨Ef, effects⟩ := base.effects
  rw [emit_eq effects, Returns_ok]
  exact ⟨base.put_effects _, q.trans (emit_quiet effects quiet)⟩

open Elixir.Vsr.Replica in
theorem emit_persist_qb {v₀ v : Term} {L : List Term} {O : Int} {C : Term} {ks : List String}
    (holds : QB v₀ L O C ks v) (mem : "log_write" ∈ ks) :
    Returns (QB v₀ L O C ks) («emit_persist/1» v) := by
  obtain ⟨base, q⟩ := holds
  obtain ⟨E, rfl⟩ := base.map
  unfold «emit_persist/1»
  dsimp only
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := QB v₀ L O C ks) ?_ fun v' holds' => ?_
  · rcases update_cases (.atom "log_write") (.atom "nil") E with updated | ⟨e, raised, ne⟩
    · rw [updated, Returns_ok]
      exact ⟨base.put, q.trans (Quiet.put mem)⟩
    · rw [raised, Returns_error]; exact ne
  refine Returns.bind (durable_total _) fun _ _ => ?_
  read_any
  exact emit_qb holds' fun to m h => by simp at h

open Elixir.Vsr.Replica in
theorem emit_replies_qb (depth : Nat) {v₀ v : Term} {L : List Term} {O : Int} {C : Term} {ks : List String}
    (holds : QB v₀ L O C ks v) (executed : List Term) :
    Returns (QB v₀ L O C ks) («emit_replies/2» (disp depth) v (Term.list executed)) := by
  unfold «emit_replies/2»
  simp only [Except.pure_eq_ok, Except.ok_bind]
  refine reduce_list _ (QB v₀ L O C ks) _ (fun x a holds => ?_) executed v holds
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-emit_replies/2-fun-0-/2».pure]
  unfold «-emit_replies/2-fun-0-/2»
  split
  · read
    read
    unfold «emit_reply/4»
    obtain ⟨_, rfl⟩ := holds.1.map
    read
    exact emit_qb holds fun to m h => by simp at h
  · simp

/-- The keys executing committed operations changes. -/
def committedKeys : List String := ["commit_number", "inner", "client_table", "log_write"]

open Elixir.Vsr.Replica in
/-- `apply_committed_operations/3` to a larger commit-number `n` sets it, and
changes nothing else but the state machine and the client table, besides
effects other than sends. -/
theorem apply_committed_any (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) (n : Int) (larger : C < n) :
    Returns (QB v L O (.integer n) committedKeys)
      («apply_committed_operations/3» (disp (depth + 2)) v (.integer n) (.atom "true")) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «apply_committed_operations/3»
  dsimp only
  have commit := bound_iff.mp base.commit
  simp only [Erlang.erlang.«map_get/2», commit, Erlang.erlang.«=</2_integers», Except.ok_bind,
    Except.tryWith_ok, Except.pure_eq_ok]
  have small : ¬ n ≤ C := by omega
  simp only [small, ↓reduceIte, Except.guard_ok, Term.false]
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
  case inr =>
    simp only [raised, Except.error_bind, Except.ok_bind, Returns_error]
    exact ne
  have table' : Bound "client_table"
      (.map (Term.mapPut (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries)))
      (.map T) := (table.put (by decide)).put (by decide)
  simp only [updated, Except.ok_bind, update_bound table']
  have holds : QB (.map entries) L O (.integer n) committedKeys
      (.map (Term.mapPut (.atom "client_table") (.map T')
        (Term.mapPut (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries)))) :=
    ⟨((base.put_commit _).put (by decide)).put_table T',
      ((Quiet.put (by simp [committedKeys])).trans (Quiet.put (by simp [committedKeys]))).trans
        (Quiet.put (by simp [committedKeys]))⟩
  refine Returns.bind (Q := fun _ => True) (andAlso_total _ (by simp) (primary?_total _ base)) fun _ _ => ?_
  try simp only [Except.guard_ok]
  split
  · simpa using holds
  · refine Returns.bind (emit_persist_qb holds (by simp [committedKeys])) fun _ holds' => ?_
    exact emit_replies_qb _ holds' executed

/-- Each element of the list paired with a result. -/
def PairsOf (l₀ : List Term) (v : Term) : Prop :=
  ∃ ys a, v = .tuple #[Term.list ys, a] ∧ ∀ y ∈ ys, ∃ x ∈ l₀, ∃ r, y = .tuple #[x, r]

theorem mapfoldl_pairs (d : Dispatcher) (f : Term) (l₀ : List Term)
    (each : ∀ x ∈ l₀, ∀ a, Returns (fun t => ∃ r a', t = .tuple #[.tuple #[x, r], a']) (d.pure f #[x, a])) :
    ∀ (l : List Term) (a : Term), (∀ x ∈ l, x ∈ l₀) →
      Returns (PairsOf l₀) (Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3» d (Term.list l) a f)
  | [], a, _ => by
    unfold Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3»
    simp only [Term.list, Erlang.erlang.«is_function/2»]
    split <;> simp_all [Erlang.erlang.«error/2»] <;> split <;> simp_all [PairsOf]
    all_goals first | exact ⟨[], a, rfl, by simp⟩ | exact ⟨[], rfl, by simp⟩
  | x :: rest, a, sub => by
    unfold Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3»
    refine Returns.bind (each x (sub x List.mem_cons_self) a) fun r ⟨res, a', hr⟩ => ?_
    subst hr
    simp only []
    refine Returns.bind (mapfoldl_pairs d f l₀ each rest a' fun y hy => sub y (List.mem_cons_of_mem _ hy))
      fun r' ⟨ys, a'', hr', all⟩ => ?_
    subst hr'
    simp only [Returns_pure]
    refine ⟨_ :: ys, a'', rfl, fun y hy => ?_⟩
    rcases List.mem_cons.mp hy with rfl | hy
    · exact ⟨x, sub x List.mem_cons_self, res, rfl⟩
    · exact all y hy

open Elixir.Vsr.Replica in
theorem execute_pair (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) (entry inner : Term) :
    Returns (fun t => ∃ r a', t = .tuple #[.tuple #[entry, r], a']) («execute/3» (disp (depth + 1)) v entry inner) := by
  unfold «execute/3»
  simp only [Except.pure_eq_ok, Except.ok_bind, disp, Erlang.program.«Elixir.Vsr.Replica:-execute/3-fun-0-/0».pure]
  refine Returns.bind (execute_fun_total depth base entry inner) fun _ _ => ?_
  split
  · simp only [Returns_ok]; exact ⟨_, _, rfl⟩
  · simp

open Elixir.Vsr.Replica in
/-- Executing committed operations keeps the client table in agreement with
the log: it records the results of log entries. -/
theorem apply_committed_table (depth : Nat) {v : Term} {L : List Term} {O C : Int} {T : List (Term × Term)}
    (base : Base v L O (.integer C)) (bound : Bound "client_table" v (.map T)) (ok : TableOk T L)
    (n : Int) (reply : Term) :
    Returns (fun v' => ∃ T', Bound "client_table" v' (.map T') ∧ TableOk T' L)
      («apply_committed_operations/3» (disp (depth + 2)) v (.integer n) reply) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «apply_committed_operations/3»
  dsimp only
  have commit := bound_iff.mp base.commit
  simp only [Erlang.erlang.«map_get/2», commit, Erlang.erlang.«=</2_integers», Except.ok_bind,
    Except.tryWith_ok, Except.pure_eq_ok]
  by_cases small : n ≤ C
  · simp only [small, ↓reduceIte, Except.guard_ok, Term.true, Returns_ok]
    exact ⟨T, bound, ok⟩
  simp only [small, ↓reduceIte, Except.guard_ok, Term.false]
  simp only [base.log, base.commit, Except.pure_eq_ok, Except.ok_bind]
  tbind
  refine Returns.bind (Q := fun t => ∃ l', t = Term.list l' ∧ ∀ x ∈ l', x ∈ L) ?_ fun entries' ⟨l, hl, sub⟩ => ?_
  · unfold «log_entries_range/3»
    simp only [Except.pure_eq_ok, Except.ok_bind]
    refine filter_sub _ _ (fun x => ?_) L
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-log_entries_range/3-fun-0-/1».pure]
    unfold «-log_entries_range/3-fun-0-/3»
    read
    exact andAlso_total _ (by total) (by read_only; total)
  subst hl
  read
  refine Returns.bind (Q := PairsOf L) ?_ fun r paired => ?_
  · unfold Elixir.Enum.«map_reduce/3»
    simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
    refine mapfoldl_pairs _ _ L (fun x _ a => ?_) l _ sub
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-0-/2».pure]
    unfold «-apply_committed_operations/3-fun-0-/3»
    exact execute_pair depth base x a
  obtain ⟨executed, inner, rfl, pairs⟩ := paired
  simp only [bound, Except.pure_eq_ok, Except.ok_bind]
  refine Returns.bind (reduce_list_mem _ (fun _ a => ∃ T', a = .map T' ∧ TableOk T' L) _ executed
    (fun done y a hy ⟨A, ha, okA⟩ => ?_) _ ⟨T, rfl, ok⟩) fun t ⟨T', ht, ok'⟩ => ?_
  · subst ha
    obtain ⟨x, hx, res, rfl⟩ := pairs y hy
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-1-/2».pure]
    unfold «-apply_committed_operations/3-fun-1-/2»
    exact record_result_ok okA hx res
  subst ht
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound base.commit, Except.ok_bind]
  rcases update_cases (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries) with
    updated | ⟨e, raised, ne⟩
  case inr =>
    simp only [raised, Except.error_bind, Except.ok_bind, Returns_error]
    exact ne
  have table' : Bound "client_table"
      (.map (Term.mapPut (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries)))
      (.map T) := (bound.put (by decide)).put (by decide)
  simp only [updated, Except.ok_bind, update_bound table']
  let v₁ := Term.map (Term.mapPut (.atom "client_table") (.map T')
    (Term.mapPut (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries)))
  have holds : QB v₁ L O (.integer n) ["log_write"] v₁ :=
    ⟨((base.put_commit _).put (by decide)).put_table T', Quiet.refl _ _⟩
  have finish : ∀ v', QB v₁ L O (.integer n) ["log_write"] v' →
      ∃ T'', Bound "client_table" v' (.map T'') ∧ TableOk T'' L := fun v' ⟨_, quiet⟩ =>
    ⟨T', quiet.1 _ (by simp) _ Bound.put_same, ok'⟩
  refine Returns.bind (Q := fun _ => True) (andAlso_total _ (by simp) (primary?_total _ base)) fun _ _ => ?_
  try simp only [Except.guard_ok]
  split
  · simpa using finish _ holds
  · refine Returns.bind (emit_persist_qb holds (by simp)) fun _ holds' => ?_
    exact (emit_replies_qb _ holds' executed).mono finish

open Elixir.Vsr.Replica in
theorem apply_committed2_table (depth : Nat) {v : Term} {L : List Term} {O C : Int} {T : List (Term × Term)}
    (base : Base v L O (.integer C)) (bound : Bound "client_table" v (.map T)) (ok : TableOk T L) (n : Int) :
    Returns (fun v' => ∃ T', Bound "client_table" v' (.map T') ∧ TableOk T' L)
      («apply_committed_operations/2» (disp (depth + 2)) v (.integer n)) := by
  unfold «apply_committed_operations/2»
  exact apply_committed_table depth base bound ok n _

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
