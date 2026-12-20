module

public import Refine.Safety

@[expose] public section

/-! Liveness of the code, the replica's part: the steps the model's liveness
argument (`Vrr/Liveness.lean`) has a replica take, the code takes. Each such
step returns, raising nothing, and refines the model (`Yields`, where the
counters law and the refinement allow a step to crash).

`step_live`: a replica that holds of a reachable system takes every event the
refinement handles without raising, given two things of the application. Every
command in the system is one `Vsr.LawKv` executes (`CmdsOk CmdGood`, which
`CmdsOk.step` carries from step to step given that requests carry such
operations), and the event is clean (`Clean`: a REQUEST's operation is one
`Vsr.LawKv` executes, a GET-REQUEST-NUMBER names its client). The handlers
that execute committed operations are proved once, raising nothing under such
a condition (`Ret`). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop}

/-- A replica that holds of the model takes a primary-inactivity timeout: the
step returns, and refines steps of the model. -/
theorem timeout_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r : Term} (holds : Holds (disp (depth + 2)) ids p r s) :
    Yields (StepOut A ids p r s)
      (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r (.atom "primary_inactivity_timeout")) := by
  obtain ⟨L, C, base⟩ := holds.base
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_timeout]
    exact timeout_post depth holds.named base holds.abs holds.mem holds.effects)

/-- A replica that holds of a reachable system takes DO-VIEW-CHANGE from the
network: the step returns, and refines steps of the model, given that every
command in the system is one `Vsr.LawKv` executes. -/
theorem dvc_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {w lnv k : Nat} {cmds : List Term} (holds : Holds (disp (depth + 2)) ids p r s)
    (reach : Vrr.Reachable s) (event : MsgAbs ids (ids p) e (.doViewChange w cmds lnv k q.val))
    (sent : .doViewChange w cmds lnv k q.val ∈ s.msgs) (good : Vrr.CmdsOk CmdGood s) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨L, C, base⟩ := holds.base
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_dvc depth event]
    exact (dvc_post depth event holds.named base holds.abs holds.mem holds.effects sent
      (fun s' steps => own_dvc_of_reachable (steps.reachable reach)) (fun s' steps => steps.reachable reach)
      (G := True) fun _ => ⟨good, ⟨_, base.log⟩, holds.write⟩).yields trivial |>.mono fun _ h => h.1)

/-- A replica that holds of a reachable system takes START-VIEW from the
network: the step returns, and refines steps of the model, given that every
command in the system is one `Vsr.LawKv` executes. -/
theorem start_view_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {w k : Nat} {Ll cmds : List Term} (holds : Holds (disp (depth + 2)) ids p r s)
    (reach : Vrr.Reachable s) (event : StartViewEvent e w Ll cmds k) (sent : .startView w cmds k ∈ s.msgs)
    (good : Vrr.CmdsOk CmdGood s) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨L, C, base⟩ := holds.base
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  obtain ⟨-, -, -, le, -⟩ := inv.msg_inv _ sent
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  obtain ⟨L', log', logAbs⟩ := holds.abs.log
  have hL := list_inj (bound_unique base.log log')
  subst hL
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_start_view depth event]
    exact (start_view_post depth event holds.named base holds.abs holds.mem holds.effects sent le
      (inv.commit_le p) (fun s' st => (Vrr.monotone reach ⟨p, .inl st⟩ p).2.2)
      (G := True) fun _ => ⟨good, ⟨_, base.log⟩, holds.write⟩).yields trivial |>.mono fun _ h => h.1)

/-- A replica that holds of a reachable system takes PREPARE from the network:
the step returns, and refines steps of the model, given that every command in
the system is one `Vsr.LawKv` executes. -/
theorem prepare_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e cmd : Term} {v n k : Nat} (holds : Holds (disp (depth + 2)) ids p r s) (reach : Vrr.Reachable s)
    (event : PrepareEvent e v cmd n k) (sent : .prepare v cmd n k ∈ s.msgs) (good : Vrr.CmdsOk CmdGood s) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨L, C, base⟩ := holds.base
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  obtain ⟨-, -, -, -, lt, -⟩ := inv.msg_inv _ sent
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  obtain ⟨L', log', logAbs⟩ := holds.abs.log
  have hL := list_inj (bound_unique base.log log')
  subst hL
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_prepare depth event]
    exact (prepare_post depth event holds.named base holds.abs holds.mem holds.effects sent (Nat.le_of_lt lt)
      (inv.commit_le p) (G := True) fun _ => ⟨good, ⟨_, base.log⟩, holds.write⟩).yields trivial
      |>.mono fun _ h => h.1)

/-- A replica that holds of a system takes PREPARE-OK from the network: the
step returns, and refines steps of the model, given that every command in the
system is one `Vsr.LawKv` executes. -/
theorem prepare_ok_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {v n : Nat} (holds : Holds (disp (depth + 2)) ids p r s) (event : PrepareOkEvent ids e v n q)
    (sent : .prepareOk v n q.val ∈ s.msgs) (good : Vrr.CmdsOk CmdGood s) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨L, C, base⟩ := holds.base
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_prepare_ok depth event]
    exact (prepare_ok_post depth event holds.named base holds.abs holds.mem holds.effects sent
      (G := True) fun _ => good).yields trivial |>.mono fun _ h => h.1)

/-- A replica that holds of a system takes a heartbeat tick: the step returns,
and refines steps of the model. -/
theorem heartbeat_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r : Term} (holds : Holds (disp (depth + 2)) ids p r s) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r (.atom "heartbeat_tick")) := by
  obtain ⟨L, C, base⟩ := holds.base
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_heartbeat]
    exact heartbeat_post _ holds.named base holds.abs holds.mem holds.effects)

/-- A replica that holds of a reachable system takes REQUEST from a client:
the step returns, and refines steps of the model, given that every command in
the system, and the request's operation, is one `Vsr.LawKv` executes. -/
theorem request_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e client op q : Term} (holds : Holds (disp (depth + 2)) ids p r s) (reach : Vrr.Reachable s)
    (event : RequestEvent e client op q) (good : Vrr.CmdsOk CmdGood s) (goodOp : GoodOp op)
    (asked : A (.tuple #[client, q, op])) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨L, C, base⟩ := holds.base
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  obtain ⟨T, Lt, bound, lb, table⟩ := holds.abs.table
  rw [list_inj (bound_unique lb base.log)] at table
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_request depth event]
    exact (request_post depth event holds.named base holds.abs holds.mem holds.effects bound table
      (inv.commit_le p) asked (G := True) fun _ => ⟨good, ⟨⟨_, base.log⟩, holds.write⟩, goodOp⟩).yields trivial
      |>.mono fun _ h => h.1)

/-- A replica that holds of a system takes GET-STATE from the network: the
step returns, and refines steps of the model. -/
theorem get_state_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {v n : Nat} (holds : Holds (disp (depth + 2)) ids p r s) (event : GetStateEvent ids e v n q)
    (sent : .getState v n q.val ∈ s.msgs) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨L, C, base⟩ := holds.base
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_get_state depth event]
    exact get_state_post depth event holds.named base holds.abs holds.mem holds.effects sent)

/-- A replica that holds of a system takes START-VIEW-CHANGE from the network:
the step returns, and refines steps of the model. -/
theorem svc_yields (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {w : Nat} (holds : Holds (disp (depth + 2)) ids p r s) (event : SvcEvent ids e w q)
    (sent : .startViewChange w q.val ∈ s.msgs) :
    Yields (StepOut A ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨L, C, base⟩ := holds.base
  exact step_yields holds.abs base.struct holds.effects holds.write (by
    rw [route_svc depth event]
    exact svc_post depth event holds.named base holds.abs holds.mem holds.effects sent)

/-- What crash-freedom asks of an event beyond `Handled`: a REQUEST's
operation is one `Vsr.LawKv` executes, and a GET-REQUEST-NUMBER names its
client. -/
def Clean (e : Term) : Prop :=
  (∀ client op q, RequestEvent e client op q → GoodOp op) ∧
    (Bound "__struct__" e (.atom "Elixir.Vsr.Message.GetRequestNumber") → ∃ client, Bound "client_id" e client)

/-- A replica that holds of a reachable system takes any event the refinement
handles: the step returns, raising nothing, and refines steps of the model,
given that every command in the system is one `Vsr.LawKv` executes and that
the event is clean. -/
theorem step_live (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} (reach : Vrr.Reachable s) (holds : Holds (disp (depth + 2)) ids p r s)
    (event : Handled ids p s e) (good : Vrr.CmdsOk CmdGood s) (clean : Clean e) :
    Yields (StepOut (Asked e) ids p r s) (Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e) := by
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  cases event with
  | request event => exact request_yields depth holds reach event good (clean.1 _ _ _ event) ⟨_, _, _, event, rfl⟩
  | getRequestNumber struct =>
    obtain ⟨client, named_client⟩ := clean.2 struct
    obtain ⟨L, C, base⟩ := holds.base
    exact step_yields holds.abs base.struct holds.effects holds.write (by
      rw [route_get_request_number _ struct]
      exact get_request_number_strict holds.named holds.abs holds.mem holds.effects struct named_client)
  | prepare event sent => exact prepare_yields depth holds reach event sent good
  | prepareOk event sent => exact prepare_ok_yields depth holds event sent good
  | commit event sent =>
    obtain ⟨L, C, base⟩ := holds.base
    exact step_yields holds.abs base.struct holds.effects holds.write (by
      rw [route_commit depth event]
      exact (commit_post depth event holds.named base holds.abs holds.mem holds.effects sent
        (G := True) fun _ => good).yields trivial)
  | startViewChange event sent => exact svc_yields depth holds event sent
  | doViewChange event sent => exact dvc_yields depth holds reach event sent good
  | startView event sent => exact start_view_yields depth holds reach event sent good
  | getState event sent => exact get_state_yields depth holds event sent
  | newState event sent =>
    obtain ⟨-, R, -, -, -, -, -, le, -⟩ := inv.msg_inv _ sent
    obtain ⟨L, C, base⟩ := holds.base
    have hC : C = (s.procs p).commitNum := by
      have := bound_unique base.commit holds.abs.commit
      simp only [Term.integer.injEq] at this; omega
    subst hC
    obtain ⟨L', log', logAbs⟩ := holds.abs.log
    have hL := list_inj (bound_unique base.log log')
    subst hL
    exact step_yields holds.abs base.struct holds.effects holds.write (by
      rw [route_new_state depth event]
      exact (new_state_post depth event holds.named base (by rw [logAbs.length]; exact inv.commit_le p) holds.abs
        holds.mem holds.effects sent le (fun h => (inv.normal_iff p).mp h)
        (G := True) fun _ => ⟨good, ⟨_, base.log⟩, holds.write⟩).yields trivial)
  | heartbeat => exact heartbeat_yields depth holds
  | timeout => exact timeout_yields depth holds

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
