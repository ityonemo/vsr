module

public import Refine.Dvc
public import Refine.GetState
public import Vrr.Safety

@[expose] public section

/-! Every step of `Vsr.Replica` refines the model `Vrr`: from a reachable
state of the model that the replica abstracts, the step's handler is a
sequence of the model's steps of that replica, which sends every message the
step sends. What the replica holds of the model's state (`Holds`): the
abstraction, with the client table's agreement with the log; its names for
the others; and consistent counters. The step keeps it. The slices are in
the other files; here they are gathered, and the facts about messages that
some of them take are discharged by the model's invariant (`Vrr.Inv`). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop}

/-- The events `step/2` handles (`route/2`), each a message on the network or
one of the replica's timers. A client's REQUEST and GET-REQUEST-NUMBER are not
messages of the model. -/
inductive Handled (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (s : Vrr.Sys c Term) : Term → Prop where
  | request {e client op q : Term} : RequestEvent e client op q → Handled ids p s e
  | getRequestNumber {e : Term} :
      Bound "__struct__" e (.atom "Elixir.Vsr.Message.GetRequestNumber") → Handled ids p s e
  | prepare {e cmd : Term} {v n k : Nat} :
      PrepareEvent e v cmd n k → .prepare v cmd n k ∈ s.msgs → Handled ids p s e
  | prepareOk {e : Term} {v n : Nat} {q : Vrr.Replica c} :
      PrepareOkEvent ids e v n q → .prepareOk v n q.val ∈ s.msgs → Handled ids p s e
  | commit {e : Term} {v k : Nat} : CommitEvent e v k → .commit v k ∈ s.msgs → Handled ids p s e
  | startViewChange {e : Term} {w : Nat} {q : Vrr.Replica c} :
      SvcEvent ids e w q → .startViewChange w q.val ∈ s.msgs → Handled ids p s e
  | doViewChange {e : Term} {w lnv k : Nat} {cmds : List Term} {q : Vrr.Replica c} :
      MsgAbs ids (ids p) e (.doViewChange w cmds lnv k q.val) →
      .doViewChange w cmds lnv k q.val ∈ s.msgs → Handled ids p s e
  | startView {e : Term} {w k : Nat} {Ll cmds : List Term} :
      StartViewEvent e w Ll cmds k → .startView w cmds k ∈ s.msgs → Handled ids p s e
  | getState {e : Term} {v n : Nat} {q : Vrr.Replica c} :
      GetStateEvent ids e v n q → .getState v n q.val ∈ s.msgs → Handled ids p s e
  | newState {e : Term} {v n k : Nat} {cmds : List Term} :
      NewStateEvent e v cmds n k → .newState v cmds n k p.val ∈ s.msgs → Handled ids p s e
  | heartbeat : Handled ids p s (.atom "heartbeat_tick")
  | timeout : Handled ids p s (.atom "primary_inactivity_timeout")

/-- In view change, a replica's commit-number is at most that of each
DO-VIEW-CHANGE it sent for its view: it sends one, with at least its
commit-number, and never two that differ. -/
theorem own_dvc_of_reachable {p : Vrr.Replica c} {s : Vrr.Sys c Term} (reach : Vrr.Reachable s) :
    OwnDvc p s := by
  intro vc log lnv k sent
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  cases hsent : (s.procs p).dvcSent
  · exact absurd sent (inv.no_dvc p vc hsent log lnv k)
  · obtain ⟨k₀, ge, mine⟩ := inv.own_dvc p vc hsent
    obtain ⟨_, _, _, _, _, _, _, _, _, _, _, unique⟩ := inv.msg_inv _ mine
    rw [(unique _ _ _ sent).2.2]
    exact ge

/-- What the replica `p` holds of the model's state `s`: `s` abstracts it,
its vote tallies are of messages on the network, it names the others as the
model does, its counters are consistent, and it has no effects pending. -/
structure Holds (d : Dispatcher) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r : Term)
    (s : Vrr.Sys c Term) : Prop where
  abs : Abs r (s.procs p)
  mem : Mem ids p r s
  named : Named d ids p r
  base : ∃ (L : List Term) (C : Nat), Base r L L.length (.integer C)
  effects : Bound "effects" r .nil
  /-- The replica's last write has been carried out. -/
  write : Bound "log_write" r (.atom "nil")

/-- A replica that keeps the fixed keys of one with consistent counters, and
that the model abstracts, has consistent counters. -/
theorem base_of_abs {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r r' : Term} {L : List Term} {O : Int} {C : Term} (base : Base r L O C) (fixed : FixedKeys r r')
    (abs : Abs r' (s.procs p)) (mem : Mem ids p r' s) (effects : Bound "effects" r' .nil) :
    ∃ (L' : List Term) (C' : Nat), Base r' L' L'.length (.integer C') := by
  obtain ⟨L', log, logAbs⟩ := abs.log
  obtain ⟨T, -, table, -⟩ := abs.table
  obtain ⟨Q, votes, -⟩ := mem.svcs
  obtain ⟨D, dvcs, -⟩ := mem.dvcs
  obtain ⟨n, size, one⟩ := base.cluster
  obtain ⟨R, M, replicas, shape⟩ := base.replicas
  refine ⟨L', (s.procs p).commitNum, fixed _ (by simp [fixedKeys]) _ base.struct, log,
    by rw [logAbs.length]; exact abs.op, abs.commit, ⟨[], effects⟩,
    fixed _ (by simp [fixedKeys]) _ base.module, ⟨n, fixed _ (by simp [fixedKeys]) _ size, one⟩,
    ⟨_, votes⟩, ⟨T, table⟩, ⟨R, M, fixed _ (by simp [fixedKeys]) _ replicas, shape⟩, ⟨D, dvcs⟩⟩

/-- The command a REQUEST `e` asks for: the only command a step on `e` brings
in (§5.2). -/
def Asked (e cmd : Term) : Prop := ∃ client op q, RequestEvent e client op q ∧ cmd = .tuple #[client, q, op]

/-- A step of the replica `p`, from a reachable state of the model that it
holds of, refines the model: the model reaches, by steps of `p` that bring in
only the command `e` asks for, if any, a state that
the new replica holds of, in which every message the step sends is on the
network; and its one write to disk keeps a disk that held `r` holding the
replica, after any of its effects but none (§8). -/
theorem step_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r e r' effs : Term}
    (reach : Vrr.Reachable s) (holds : Holds (disp (depth + 2)) ids p r s) (event : Handled ids p s e)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    ∃ s', Steps (Asked e) p s s' ∧ Vrr.Reachable s' ∧ Holds (disp (depth + 2)) ids p r' s' ∧ Sent ids effs s'.msgs (Vrr.committed (s'.procs p)) ∧
      DiskStep r r' effs := by
  obtain ⟨abs, mem, named, ⟨L, C, base⟩, effects, -⟩ := holds
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  suffices h : ∃ s', Steps (Asked e) p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs (Vrr.committed (s'.procs p)) ∧
      FixedKeys r r' ∧ Bound "effects" r' .nil ∧ Bound "log_write" r' (.atom "nil") ∧ DiskStep r r' effs by
    obtain ⟨s', steps, abs', mem', sent', fixed, effects', write', disk⟩ := h
    exact ⟨s', steps, steps.reachable reach,
      ⟨abs', mem', named.of_fixed fixed, base_of_abs base fixed abs' mem' effects', effects', write'⟩, sent', disk⟩
  have C_le : C ≤ L.length := by
    have hC := bound_unique base.commit abs.commit
    simp only [Term.integer.injEq] at hC
    obtain ⟨L', hL', logAbs⟩ := abs.log
    have hL := list_inj (bound_unique base.log hL')
    have := inv.commit_le p
    rw [hL, logAbs.length]; omega
  cases event with
  | request event => exact request_refines depth event named base effects C_le ⟨_, _, _, event, rfl⟩ stepped s abs mem (by simp)
  | getRequestNumber struct => exact get_request_number_refines depth struct effects stepped s abs mem (by simp)
  | prepare event sent =>
    obtain ⟨-, -, -, -, lt, -⟩ := inv.msg_inv _ sent
    exact prepare_refines depth event named base effects (Nat.le_of_lt lt) C_le stepped s abs mem (by simpa using sent)
  | prepareOk event sent => exact prepare_ok_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | commit event sent => exact commit_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | startViewChange event sent => exact svc_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | doViewChange event sent =>
    exact dvc_refines depth event named base effects (fun _ h => own_dvc_of_reachable h) stepped s reach abs mem sent
  | startView event sent =>
    obtain ⟨-, -, -, le, -⟩ := inv.msg_inv _ sent
    exact start_view_refines depth event named base effects le C_le stepped s reach abs mem sent
  | getState event sent => exact get_state_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | newState event sent =>
    obtain ⟨-, R, -, -, -, -, -, le, -⟩ := inv.msg_inv _ sent
    exact new_state_refines depth event named base C_le effects le stepped s abs mem sent
      (fun h => ((inv.normal_iff p).mp h))
  | heartbeat => exact heartbeat_refines depth named base effects stepped s abs mem (by simp)
  | timeout => exact timeout_refines depth named base effects stepped s abs mem (by simp)

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
