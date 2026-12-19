module

public import Refine.Abs

@[expose] public section

/-! `step/2` refines the model when the handler of its event does. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

open Elixir.Vsr.Laws.ReplicaCountersTest

variable {c : Vrr.Config} {r₀ : Term}

theorem Abs.map {r : Term} {ps : Vrr.ProcState Term} (abs : Abs r ps) : ∃ E, r = .map E := by
  obtain ⟨E, rfl, -⟩ := Term.getMapKeys_eq_cons abs.view
  exact ⟨E, rfl⟩

/-- What a handler has done so far, from the system `s`: model steps of `p`
reach `s'`, where `p` is in a state of the replica `v`, and the network holds
every modelled message its effects send. -/
def PostAt (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r₀ : Term) (s s' : Vrr.Sys c Term) (v : Term) :
    Prop :=
  Steps p s s' ∧ Abs v (s'.procs p) ∧ Mem ids p v s' ∧ Fixed r₀ v ∧
    ∃ L, Bound "effects" v (Term.list L) ∧ SendsOk ids L s'.msgs

/-- What a handler leaves: `PostAt` some system. -/
def Post (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r₀ : Term) (s : Vrr.Sys c Term) (v : Term) :
    Prop :=
  ∃ s', PostAt ids p r₀ s s' v

theorem PostAt.post {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v : Term}
    (post : PostAt ids p r₀ s s' v) : Post ids p r₀ s v := ⟨s', post⟩

/-- Emitting an effect other than a send. -/
theorem emit_other {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v x : Term}
    (post : PostAt ids p r₀ s s' v) (notSend : ∀ to m, x ≠ .tuple #[.atom "send", to, m]) :
    Returns (PostAt ids p r₀ s s') (Elixir.Vsr.Replica.«emit/2» v x) := by
  obtain ⟨steps, abs, mem, fixed, L, effects, ok⟩ := post
  obtain ⟨E, rfl⟩ := abs.map
  unfold Elixir.Vsr.Replica.«emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Returns_ok]
  exact ⟨steps, abs.put _, mem.put _, fixed.put _, x :: L, Bound.put_same, ok.other notSend⟩

/-- Emitting a send of a message the network holds. -/
theorem emit_send {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v to m : Term}
    {M : Vrr.Msg Term} (post : PostAt ids p r₀ s s' v) (abs : MsgAbs ids to m M) (mem' : M ∈ s'.msgs) :
    Returns (PostAt ids p r₀ s s') (Elixir.Vsr.Replica.«emit/2» v (.tuple #[.atom "send", to, m])) := by
  obtain ⟨steps, abs', mem, fixed, L, effects, ok⟩ := post
  obtain ⟨E, rfl⟩ := abs'.map
  unfold Elixir.Vsr.Replica.«emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Returns_ok]
  exact ⟨steps, abs'.put _, mem.put _, fixed.put _, _ :: L, Bound.put_same, ok.send abs mem'⟩

theorem reverse_eq (d : Dispatcher) (l : List Term) :
    Elixir.Enum.«reverse/1» d (Term.list l) = .ok (Term.list l.reverse) := by
  unfold Elixir.Enum.«reverse/1»
  match l with
  | [] => rfl
  | [_] => rfl
  | [_, _] => rfl
  | x :: y :: z :: rest =>
    simp only [Term.list]
    have tail : Term.cons z (Term.list rest) = Term.list (z :: rest) := by simp [Term.list]
    have head : Term.cons y (Term.cons x Term.nil) = Term.list [y, x] := by simp [Term.list]
    rw [tail, head, Erlang.lists.«reverse/2_lists»]
    simp

open Elixir.Vsr.Replica in
theorem emit_persist_post {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v : Term}
    (post : PostAt ids p r₀ s s' v) : Returns (PostAt ids p r₀ s s') («emit_persist/1» v) := by
  obtain ⟨steps, abs, mem, fixed, L, effects, ok⟩ := post
  obtain ⟨E, rfl⟩ := abs.map
  unfold «emit_persist/1»
  dsimp only
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := PostAt ids p r₀ s s') ?_ fun v' post' => ?_
  · rcases update_cases (.atom "log_write") (.atom "nil") E with updated | ⟨e, raised, ne⟩
    · rw [updated, Returns_ok]
      exact ⟨steps, abs.put _, mem.put _, fixed.put _, L, effects.put (by decide), ok⟩
    · rw [raised, Returns_error]; exact ne
  refine Returns.bind (durable_total _) fun _ _ => ?_
  refine read_total _ _ _ (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback))
    fun _ => ?_
  exact emit_other post' fun to m h => by simp at h

/-- Read a field: it returns or raises. -/
macro "read_any" : tactic =>
  `(tactic| refine read_total _ _ _
      (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback)) fun _ => ?_)

open Elixir.Vsr.Replica in
/-- A step from the system `s` refines the model when its handler, `route/2`,
leaves a state of the model reached by steps of `p` that sent every modelled
message. -/
theorem refines_at {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs : Term} {s : Vrr.Sys c Term} (route : Returns (Post ids p r s) («route/2» d e r))
    (stepped : «step/2» d r e = .ok (.tuple #[r', effs])) :
    ∃ s', Steps p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs ∧ Fixed r r' ∧ Bound "effects" r' .nil := by
  have returns : Returns (fun out => ∃ r₁ e₁, out = .tuple #[r₁, e₁] ∧
      ∃ s', Steps p s s' ∧ Abs r₁ (s'.procs p) ∧ Mem ids p r₁ s' ∧ Sent ids e₁ s'.msgs ∧ Fixed r r₁ ∧ Bound "effects" r₁ .nil)
      («step/2» d r e) := by
    unfold «step/2»
    simp only []
    split
    · refine Returns.bind (durable_total _) fun _ _ => ?_
      refine Returns.bind route fun v post => ?_
      refine Returns.bind (durable_total _) fun _ _ => ?_
      refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
      · rw [Except.andAlso_eq]
        refine Returns.bind (Q := fun _ => True) (by simp [Erlang.erlang.«==/2»]) fun _ _ => ?_
        split
        · read_any
          simp [Erlang.erlang.«==/2»]
        · simp
        · simp
      refine Returns.bind (Q := Post ids p r s) ?_ fun v' post' => ?_
      · obtain ⟨s', post⟩ := post
        split
        · exact (emit_persist_post post).mono fun _ h => h.post
        · simpa using post.post
        · simp
      obtain ⟨s', steps, abs', mem', fixed, L, effects, ok⟩ := post'
      obtain ⟨E, rfl⟩ := abs'.map
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound effects, effects,
        Except.pure_eq_ok, Except.ok_bind, reverse_eq, Returns_ok]
      exact ⟨_, _, rfl, s', steps, abs'.put _, mem'.put _, ⟨L.reverse, rfl,
        fun to m h => ok to m (List.mem_reverse.mp h)⟩, fixed.put _, Bound.put_same⟩
    · simp
  rw [stepped, Returns_ok] at returns
  obtain ⟨r₁, e₁, same, rest⟩ := returns
  simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at same
  obtain ⟨rfl, rfl⟩ := same
  exact rest

open Elixir.Vsr.Replica in
/-- A step refines the model when its handler does, from every system. -/
theorem refines_of_route {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {known : List (Vrr.Msg Term)} {r e r' effs : Term}
    (route : ∀ s : Vrr.Sys c Term, Abs r (s.procs p) → Mem ids p r s → (∀ M ∈ known, M ∈ s.msgs) →
      Returns (Post ids p r s) («route/2» d e r))
    (stepped : «step/2» d r e = .ok (.tuple #[r', effs])) : Refines ids p known r r' effs :=
  fun s abs mem known' => refines_at (route s abs mem known') stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
