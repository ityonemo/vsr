module

public import Refine.ViewChange

@[expose] public section

/-! What a handler has emitted: the effects it has added, and the sends among
them. Liveness needs to know which messages a step sent, a fact of the code
alone. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- The replica `v` has emitted `x`. -/
def Has (x v : Term) : Prop := ∃ L, Bound "effects" v (Term.list L) ∧ x ∈ L

/-- `v'` has the effects of `v`, and maybe more emitted after them. -/
def Grows (v v' : Term) : Prop :=
  ∀ L, Bound "effects" v (Term.list L) → ∃ X, Bound "effects" v' (Term.list (X ++ L))

theorem Grows.refl (v : Term) : Grows v v := fun _ h => ⟨[], h⟩

theorem Grows.trans {u v w : Term} (a : Grows u v) (b : Grows v w) : Grows u w := fun L h => by
  obtain ⟨X, h₁⟩ := a L h
  obtain ⟨Y, h₂⟩ := b _ h₁
  exact ⟨Y ++ X, by rw [List.append_assoc]; exact h₂⟩

theorem Has.grow {x v v' : Term} (has : Has x v) (grows : Grows v v') : Has x v' := by
  obtain ⟨L, h, mem⟩ := has
  obtain ⟨X, h'⟩ := grows L h
  exact ⟨_, h', List.mem_append_right _ mem⟩

theorem Grows.of_quiet {ks : List String} {v v' : Term} (quiet : Quiet ks v v') : Grows v v' := fun L h => by
  obtain ⟨X, h', -⟩ := quiet.2 L h
  exact ⟨X, h'⟩

theorem Grows.of_keeps {ks : List String} {v v' : Term} (keeps : Keeps ks v v') (effects : "effects" ∉ ks) :
    Grows v v' := fun _ h => ⟨[], keeps _ effects _ h⟩

theorem Grows.put {k : String} {y : Term} {E : List (Term × Term)} (other : k ≠ "effects" := by decide) :
    Grows (.map E) (.map (Term.mapPut (.atom k) y E)) := fun _ h => ⟨[], h.put other⟩

theorem grows_emit {E : List (Term × Term)} {L : List Term} (effects : Bound "effects" (.map E) (Term.list L))
    (x : Term) : Grows (.map E) (.map (Term.mapPut (.atom "effects") (Term.list (x :: L)) E)) := fun L' h => by
  refine ⟨[x], ?_⟩
  rw [← list_inj (bound_unique effects h)]
  exact Bound.put_same

theorem has_emit {E : List (Term × Term)} {L : List Term} (x : Term) :
    Has x (.map (Term.mapPut (.atom "effects") (Term.list (x :: L)) E)) :=
  ⟨_, Bound.put_same, List.mem_cons_self⟩

/-- A send. -/
def sendTerm (to m : Term) : Term := .tuple #[.atom "send", to, m]

open Elixir.Vsr.Replica in
/-- A broadcast sends to every other replica. -/
theorem broadcast_has (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {v m : Term}
    {L : List Term} {O : Int} {C : Term} (base : Base v L O C) (named : Named (disp depth) ids p v) :
    Returns (fun v' => Base v' L O C ∧ Keeps emitKeys v v' ∧ Grows v v' ∧
      ∀ q, q ≠ p → Has (sendTerm (ids q) m) v') («broadcast/2» (disp depth) v m) := by
  obtain ⟨R, Ms, replicas, set⟩ := base.replicas
  obtain ⟨R', bound, -, keys, keys_eq, members⟩ := named.others
  obtain rfl := bound_unique bound replicas
  unfold «broadcast/2»
  simp only [replicas, Except.pure_eq_ok, Except.ok_bind, keys_eq]
  refine ((ret_reduce_list_mem (G := False) _ (fun done a => Base a L O C ∧ Keeps emitKeys v a ∧ Grows v a ∧
      ∀ x ∈ done, Has (sendTerm x m) a) _ rfl keys (fun done x a _ holds => ?_) v
      ⟨base, Keeps.refl _ _, Grows.refl _, by simp⟩).returns).mono
    fun v' ⟨b, k, g, has⟩ => ⟨b, k, g, fun q hq => has _ (members q hq)⟩
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-broadcast/2-fun-0-/2».pure]
  unfold «-broadcast/2-fun-0-/3»
  obtain ⟨b, k, g, has⟩ := holds
  obtain ⟨E, rfl⟩ := b.map
  obtain ⟨Ef, effects⟩ := b.effects
  rw [emit_eq effects, Ret_ok]
  refine ⟨b.put_effects _, Keeps.trans k fun k' hk y h => h.put fun eq => hk (eq ▸ by simp [emitKeys]),
    g.trans (grows_emit effects _), fun y hy => ?_⟩
  rcases List.mem_append.mp hy with hy | hy
  · exact (has y hy).grow (grows_emit effects _)
  · rw [List.mem_singleton.mp hy]
    exact has_emit _


/-- A broadcast that refines the model's step, and what it sent. -/
theorem broadcast_did (depth : Nat) {A : Term → Prop} {r₀ : Term} {ids : Vrr.Replica c → Term}
    {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v m : Term} {M : Vrr.Msg Term} {L : List Term} {O : Int}
    {C : Term} (post : PostAt A ids p r₀ s s' v) (base : Base v L O C) (named : Named (disp depth) ids p v)
    (abs : ∀ to, MsgAbs ids to m M) (sent : M ∈ s'.msgs) :
    Yields (fun v' => PostAt A ids p r₀ s s' v' ∧ Base v' L O C ∧ Keeps emitKeys v v' ∧ Grows v v' ∧
      ∃ m, (∀ to, MsgAbs ids to m M) ∧ ∀ q, q ≠ p → Has (sendTerm (ids q) m) v')
      (Elixir.Vsr.Replica.«broadcast/2» (disp depth) v m) :=
  ((broadcast_post depth post base abs sent).and_returns (broadcast_has depth base named)).mono
    fun _ ⟨post', base', keeps', grows', has'⟩ => ⟨post', base', keeps', grows', m, abs, has'⟩


open Elixir.Vsr.Replica in
/-- A backup sends PREPARE-OK for op-number `n` to the primary of its view;
the primary sends nothing. -/
theorem send_prepare_ok_did {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {ps : Vrr.ProcState Term} {v : Term} {n : Nat} {L : List Term} {O : Int} {C : Term}
    (named : Named d ids p v) (abs : Abs v ps) (op : Bound "op_number" v (.integer n)) (base : Base v L O C) :
    Returns (fun v' => Base v' L O C ∧ Keeps emitKeys v v' ∧ Grows v v' ∧
      (p ≠ Vrr.primary c ps.viewNum → ∃ m, MsgAbs ids (ids (Vrr.primary c ps.viewNum)) m
        (.prepareOk ps.viewNum n p.val) ∧ Has (sendTerm (ids (Vrr.primary c ps.viewNum)) m) v'))
      («send_prepare_ok/1» d v) := by
  obtain ⟨E, rfl⟩ := abs.map
  unfold «send_prepare_ok/1»
  rw [primary?_eq named abs, Except.ok_bind]
  by_cases pr : p = Vrr.primary c ps.viewNum
  · have yes : decide (p = Vrr.primary c ps.viewNum) = true := decide_eq_true pr
    have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
    simp only [yes, boolTerm, member, Except.guard_ok]
    split
    · rename_i h; simp at h
    · simp only [Except.pure_eq_ok, Returns_ok]
      exact ⟨base, Keeps.refl _ _, Grows.refl _, fun h => absurd pr h⟩
  · have no : decide (p = Vrr.primary c ps.viewNum) = false := decide_eq_false pr
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, boolTerm, member, Except.guard_ok, primary_eq named abs, abs.view, op, named.self,
      Except.pure_eq_ok, Except.ok_bind]
    unfold «send_to/3»
    obtain ⟨Lf, effects⟩ := base.effects
    rw [emit_eq effects, Returns_ok]
    refine ⟨base.put_effects _, fun k hk y h => h.put fun eq => hk (eq ▸ by simp [emitKeys]),
      grows_emit effects _, fun _ => ⟨_, ?_, has_emit (sendTerm _ _)⟩⟩
    refine Or.inr (Or.inl ⟨ps.viewNum, n, p, ?_, ?_, ?_, ?_, rfl⟩) <;>
      simp [Bound, Term.getMapKeys_map, Term.mapLookup]

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
