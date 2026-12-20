module

public import Refine.Table

@[expose] public section

/-! Changes to a replica that send nothing: they add only effects other than
sends, and keep the keys they do not name. Executing committed operations is
one, on the primary as on a backup. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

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

theorem SendsOk.quiet {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} {C : List Term} :
    ∀ {X : List Term}, SendsOk ids L msgs C → (∀ x ∈ X, NotSend x) → SendsOk ids (X ++ L) msgs C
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

/-- The keys executing committed operations changes. -/
def committedKeys : List String := ["commit_number", "inner", "client_table"]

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

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
