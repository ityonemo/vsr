module

public import Refine.Dvc
public import Refine.GetState
public import Vrr.Safety

@[expose] public section

/-! Every step of `Vsr.Replica` refines the model `Vrr`: from a reachable
state of the model that the replica abstracts, the step's handler is a
sequence of the model's steps of that replica, which sends every message the
step sends. The slices are in the other files; here they are gathered, and the
facts about messages that some of them take are discharged by the model's
invariant (`Vrr.Inv`). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- The events `step/2` handles (`route/2`), each a message on the network or
one of the replica's timers. A client's REQUEST and GET-REQUEST-NUMBER are not
messages of the model. -/
inductive Handled (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (s : Vrr.Sys c Term) : Term → Prop where
  | request {e client op : Term} {q : Int} : RequestEvent e client op q → Handled ids p s e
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

/-- A step of the replica `p`, from a reachable state of the model it
abstracts, refines the model: the model reaches, by steps of `p`, a state the
new replica abstracts, in which every message the step sends is on the
network. -/
theorem step_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r e r' effs : Term} {L : List Term} {C : Nat} {T : List (Term × Term)}
    (reach : Vrr.Reachable s) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (named : Named (disp (depth + 2)) ids p r) (base : Base r L L.length (.integer C))
    (effects : Bound "effects" r .nil) (bound : Bound "client_table" r (.map T)) (table : TableOk T L)
    (event : Handled ids p s e)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    ∃ s', Steps p s s' ∧ Vrr.Reachable s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs := by
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  suffices h : ∃ s', Steps p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs by
    obtain ⟨s', steps, rest⟩ := h
    exact ⟨s', steps, steps.reachable reach, rest⟩
  cases event with
  | request event => exact request_refines depth event named base effects bound table stepped s abs mem (by simp)
  | getRequestNumber struct => exact get_request_number_refines depth struct effects stepped s abs mem (by simp)
  | prepare event sent =>
    obtain ⟨-, -, -, -, lt, -⟩ := inv.msg_inv _ sent
    exact prepare_refines depth event named base effects (Nat.le_of_lt lt) stepped s abs mem (by simpa using sent)
  | prepareOk event sent => exact prepare_ok_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | commit event sent => exact commit_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | startViewChange event sent => exact svc_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | doViewChange event sent =>
    exact dvc_refines depth event named base effects (fun _ h => own_dvc_of_reachable h) stepped s reach abs mem sent
  | startView event sent => exact start_view_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | getState event sent => exact get_state_refines depth event named base effects stepped s abs mem (by simpa using sent)
  | newState event sent =>
    obtain ⟨-, R, -, -, -, -, -, le, -⟩ := inv.msg_inv _ sent
    have C_le : C ≤ L.length := by
      have hC := bound_unique base.commit abs.commit
      simp only [Term.integer.injEq] at hC
      obtain ⟨L', hL', logAbs⟩ := abs.log
      have hL := list_inj (bound_unique base.log hL')
      have := inv.commit_le p
      rw [hL, logAbs.length]; omega
    exact new_state_refines depth event named base C_le effects le stepped s abs mem (by simpa using sent)
  | heartbeat => exact heartbeat_refines depth named base effects stepped s abs mem (by simp)
  | timeout => exact timeout_refines depth named base effects stepped s abs mem (by simp)

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
