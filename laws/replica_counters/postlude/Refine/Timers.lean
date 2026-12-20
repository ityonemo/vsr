module

public import Refine.Install

@[expose] public section

/-! Steps that are not protocol messages: GET-REQUEST-NUMBER, which the model
leaves out with the clients, and the heartbeat, which is the primary's COMMIT
(§5.6). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

open Elixir.Vsr.Replica in
theorem normal_primary?_eq {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {ps : Vrr.ProcState Term} (named : Named d ids p r) (abs : Abs r ps) :
    «normal_primary?/1» d r =
      .ok (boolTerm (decide (ps.status = .normal ∧ p = Vrr.primary c ps.viewNum))) := by
  unfold «normal_primary?/1»
  have status := abs.status
  have live := abs.live
  simp only [status, Except.pure_eq_ok, Except.ok_bind]
  cases h : ps.status <;> by_cases pr : p = Vrr.primary c ps.viewNum <;>
    simp_all [statusTerm, boolTerm, Erlang.erlang.«==/2», primary?_eq named abs]

open Elixir.Vsr.Replica in
/-- A send of the message `m` to every other replica, `M` in the model
whatever its destination. -/
theorem broadcast_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {v m : Term} {M : Vrr.Msg Term} {L : List Term} {O : Int} {C : Term}
    (post : PostAt A ids p r₀ s s' v) (base : Base v L O C) (abs : ∀ to, MsgAbs ids to m M) (sent : M ∈ s'.msgs) :
    Yields (PostAt A ids p r₀ s s') («broadcast/2» (disp depth) v m) := by
  obtain ⟨R, Ms, replicas, set⟩ := base.replicas
  obtain ⟨keys, keys_eq⟩ := mapset_to_list (disp depth) set
  unfold «broadcast/2»
  simp only [replicas, Except.pure_eq_ok, Except.ok_bind, keys_eq]
  refine yields_reduce_list _ (PostAt A ids p r₀ s s') _ rfl (fun x a holds => ?_) keys v post
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-broadcast/2-fun-0-/2».pure]
  unfold «-broadcast/2-fun-0-/3»
  exact emit_send holds (abs x) sent

open Elixir.Vsr.Replica in
theorem get_request_number_post {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} (abs : Abs r (s.procs p)) (mem : Mem ids p r s) (effects : Bound "effects" r .nil) :
    Returns (Post A ids p r s) («get_request_number_impl/2» e r) := by
  have post := PostAt.start (A := A) (ids := ids) abs mem effects
  obtain ⟨E, rfl⟩ := abs.map
  unfold «get_request_number_impl/2»
  dsimp only
  split
  · read_any
    refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
    · simp only [Erlang.maps.«find/2»]
      repeat' (first | (simp_all; done) | (simp only [Except.ok_bind]) | split)
    read_any
    exact Yields.returns <| (emit_other post ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h, fun _ _ h => by
      simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true, true_and] at h
      obtain ⟨-, rfl⟩ := h
      simp [Bound, Term.getMapKeys_map, Term.mapLookup]⟩).mono fun _ h => h.post
  · simp

open Elixir.Vsr.Replica in
/-- GET-REQUEST-NUMBER from a client, naming the client, raises nothing: the
replica answers with the request-number its client table records. -/
theorem get_request_number_strict {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r e client : Term} (named : Named d ids p r) (abs : Abs r (s.procs p))
    (mem : Mem ids p r s) (effects : Bound "effects" r .nil)
    (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.GetRequestNumber"))
    (named_client : Bound "client_id" e client) :
    Yields (Post A ids p r s) («get_request_number_impl/2» e r) := by
  have post := PostAt.start (A := A) (ids := ids) abs mem effects
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons struct
  obtain ⟨T, Lt, tb, -, okT⟩ := abs.table
  have keys : Term.getMapKeys [.atom "__struct__", .atom "client_id"] (.map Ev) =
      [.atom "Elixir.Vsr.Message.GetRequestNumber", client] := by
    simp [Term.getMapKeys_map, lookup_of_bound struct, lookup_of_bound named_client]
  have reply : ∀ q, Yields (Post A ids p (.map E) s) (Elixir.Vsr.Replica.«emit/2» (.map E) (.tuple #[.atom "reply", client,
      .map [(.atom "__struct__", .atom "Elixir.Vsr.Message.RequestNumber"), (.atom "replica", ids p),
        (.atom "request_number", q)]])) := fun q =>
    (emit_other post ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h, fun _ _ h => by
      simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true, true_and] at h
      obtain ⟨-, rfl⟩ := h
      simp [Bound, Term.getMapKeys_map, Term.mapLookup]⟩).mono fun _ h => h.post
  unfold «get_request_number_impl/2»
  simp only [keys, tb, named.self, Except.pure_eq_ok, Except.ok_bind, Erlang.maps.«find/2»]
  cases found : Term.mapLookup T client with
  | none => simpa using reply _
  | some v =>
    obtain ⟨rec, res, rfl, -⟩ := okT.1 _ _ found
    simpa using reply _

open Elixir.Vsr.Replica in
/-- The heartbeat: a normal primary sends COMMIT to the others (§5.6). -/
theorem heartbeat_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r : Term} {L : List Term} {O : Int} {C : Term} (named : Named (disp depth) ids p r)
    (base : Base r L O C) (abs : Abs r (s.procs p)) (mem : Mem ids p r s) (effects : Bound "effects" r .nil) :
    Yields (Post A ids p r s) («heartbeat_tick_impl/1» (disp depth) r) := by
  unfold «heartbeat_tick_impl/1»
  rw [normal_primary?_eq named abs, Except.ok_bind]
  by_cases np : (s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum
  · have yes := decide_eq_true np
    have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
    simp only [yes, boolTerm, member, Except.guard_ok]
    split
    · rename_i h; simp at h
    obtain ⟨E, rfl⟩ := abs.map
    simp only [abs.view, abs.commit, Except.pure_eq_ok, Except.ok_bind]
    let s₁ : Vrr.Sys c Term := ⟨s.procs, s.msgs ++ [.commit (s.procs p).viewNum (s.procs p).commitNum]⟩
    have step : Vrr.Step p s s₁ := Or.inr <| Or.inl ⟨np.1, np.2.symm, rfl, rfl⟩
    have post₁ : PostAt A ids p (.map E) s s₁ (.map E) :=
      ⟨Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), abs, mem.mono rfl fun _ h => List.mem_append_left _ h, Fixed.refl _, [], effects,
        SendsOk.nil _ _ _⟩
    refine Yields.bind (broadcast_post depth post₁ base (M := .commit (s.procs p).viewNum (s.procs p).commitNum)
      (fun to => ?_) (by simp [s₁])) fun v' post' => ?_
    · refine Or.inr (Or.inr (Or.inl ⟨_, _, ?_, ?_, ?_, rfl⟩)) <;>
        simp [Bound, Term.getMapKeys_map, Term.mapLookup]
    exact (emit_other post' ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h, fun _ _ h => by simp at h⟩).mono fun _ h => h.post
  · have no := decide_eq_false np
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, boolTerm, member, Except.guard_ok, Term.true, Except.pure_eq_ok, Yields_ok]
    exact ⟨s, PostAt.start abs mem effects⟩

open Elixir.Vsr.Replica in
theorem route_heartbeat (d : Dispatcher) (r : Term) :
    «route/2» d (.atom "heartbeat_tick") r = «heartbeat_tick_impl/1» d r := by
  unfold «route/2»; rfl

open Elixir.Vsr.Replica in
theorem route_get_request_number (d : Dispatcher) {r e : Term}
    (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.GetRequestNumber")) :
    «route/2» d e r = «get_request_number_impl/2» e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons struct
  unfold «route/2»
  simp only [struct]

/-- A heartbeat tick refines the model. -/
theorem heartbeat_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r r' effs : Term} {L : List Term} {O : Int} {C : Term} (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L O C) (effects : Bound "effects" r .nil)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r (.atom "heartbeat_tick") =
      .ok (.tuple #[r', effs])) :
    Refines A ids p [] r r' effs :=
  refines_of_route (fun s abs mem _ => by
    rw [route_heartbeat]
    exact (heartbeat_post _ named base abs mem effects).returns) stepped

/-- A GET-REQUEST-NUMBER refines the model: it changes nothing the model has. -/
theorem get_request_number_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs : Term} (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.GetRequestNumber"))
    (effects : Bound "effects" r .nil)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    Refines A ids p [] r r' effs :=
  refines_of_route (fun s abs mem _ => by
    rw [route_get_request_number _ struct]
    exact get_request_number_post abs mem effects) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
