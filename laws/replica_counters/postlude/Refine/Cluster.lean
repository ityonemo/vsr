module

public import Refine.Fresh
public import Vrr.Liveness

@[expose] public section

/-! A cluster of `Vsr.Replica`s refines the model: every run of the code's
replicas, from a clean start, delivering messages from a network that never
forgets them, is matched by a run of `Vrr`. The model's safety, such as
Agreement (S1), then holds of the code. A step that raises is a crash, which
this leaves out. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- The code's cluster: a replica for each of the model's, and the network,
the sends `{to, message}` so far. A message stays on the network once
delivered, as in the model, so it may be delivered again or never. -/
structure Cluster (c : Vrr.Config) where
  reps : Vrr.Replica c → Term
  net : List (Term × Term)

/-- The sends among a step's effects. -/
def sends (E : List Term) : List (Term × Term) :=
  E.filterMap fun x => match x with
    | .tuple ⟨[.atom "send", to, m]⟩ => some (to, m)
    | _ => none

theorem mem_sends {E : List Term} {to m : Term} (h : (to, m) ∈ sends E) :
    Term.tuple #[.atom "send", to, m] ∈ E := by
  obtain ⟨x, hx, eq⟩ := List.mem_filterMap.mp h
  split at eq
  · simp only [Option.some.injEq, Prod.mk.injEq] at eq
    obtain ⟨rfl, rfl⟩ := eq
    exact hx
  · simp at eq

/-- The events a replica `p` of the cluster may take: a protocol message on the
network for it, a client's REQUEST or GET-REQUEST-NUMBER, or one of its
timers. -/
inductive Delivered (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (net : List (Term × Term)) :
    Term → Prop where
  | message {e : Term} {tag : String} : (ids p, e) ∈ net → tag ∈ modelled →
      Bound "__struct__" e (.atom tag) → Delivered ids p net e
  | request {e client op q : Term} : RequestEvent e client op q → Delivered ids p net e
  | getRequestNumber {e : Term} :
      Bound "__struct__" e (.atom "Elixir.Vsr.Message.GetRequestNumber") → Delivered ids p net e
  | heartbeat : Delivered ids p net (.atom "heartbeat_tick")
  | timeout : Delivered ids p net (.atom "primary_inactivity_timeout")

/-- A step of the cluster: a replica takes an event and does not crash; its
sends join the network. -/
def ClusterStep (d : Dispatcher) (ids : Vrr.Replica c → Term) (cs cs' : Cluster c) : Prop :=
  ∃ p e r' E, Delivered ids p cs.net e ∧
    Elixir.Vsr.Replica.«step/2» d (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
    cs' = ⟨Vrr.update cs.reps p r', cs.net ++ sends E⟩

/-- Every modelled message on the code's network is one of the model's. -/
def NetOk (ids : Vrr.Replica c → Term) (net : List (Term × Term)) (msgs : List (Vrr.Msg Term)) : Prop :=
  ∀ to m, (to, m) ∈ net → ∀ tag ∈ modelled, Bound "__struct__" m (.atom tag) →
    ∃ M, MsgAbs ids to m M ∧ M ∈ msgs

/-- The cluster `cs` and the model's state `s`: `s` is reachable, every
replica holds of it, and its network has every message of the code's. -/
structure ClusterRel (d : Dispatcher) (ids : Vrr.Replica c → Term) (cs : Cluster c) (s : Vrr.Sys c Term) :
    Prop where
  reach : Vrr.Reachable s
  holds : ∀ p, Holds d ids p (cs.reps p) s
  net : NetOk ids cs.net s.msgs

/-- Steps of `p` only add messages, and change only `p`. -/
theorem Steps.frame {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} (steps : Steps p s s') (reach : Vrr.Reachable s) :
    (∀ M ∈ s.msgs, M ∈ s'.msgs) ∧ ∀ q, q ≠ p → s'.procs q = s.procs q := by
  induction steps with
  | refl => exact ⟨fun _ h => h, fun _ _ => rfl⟩
  | step step _ ih =>
    obtain ⟨grow, same⟩ := Vrr.step_frame reach step
    obtain ⟨grow', same'⟩ := ih (.step reach ⟨_, Or.inl step⟩)
    exact ⟨fun M h => grow' M (grow M h), fun q hq => (same' q hq).trans (same q hq)⟩

/-- What a replica holds of a state, it holds of a later one in which it is
unchanged. -/
theorem Holds.frame {d : Dispatcher} {ids : Vrr.Replica c → Term} {q : Vrr.Replica c} {r : Term}
    {s s' : Vrr.Sys c Term} (holds : Holds d ids q r s) (grow : ∀ M ∈ s.msgs, M ∈ s'.msgs)
    (same : s'.procs q = s.procs q) : Holds d ids q r s' :=
  ⟨same ▸ holds.abs, holds.mem.mono (by rw [same]) grow, holds.named, holds.base, holds.effects⟩

/-- The code names the replicas apart. -/
theorem Named.inj {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) {q q' : Vrr.Replica c} (same : ids q = ids q') : q = q' :=
  ids_of_exact named (by rw [same]; exact Term.compareExact_self _)

/-- A protocol message for `p` that the model's network holds is an event of
`p` that the model handles. -/
theorem handled_of_msg {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r e : Term}
    {s : Vrr.Sys c Term} {M : Vrr.Msg Term} (named : Named d ids p r) (abs : MsgAbs ids (ids p) e M)
    (mem : M ∈ s.msgs) : Handled ids p s e := by
  rcases abs with ⟨v, cmd, n, k, struct, view, entry, commit, rfl⟩ |
    ⟨v, n, q, struct, view, op, replica, rfl⟩ | ⟨v, k, struct, view, commit, rfl⟩ |
    ⟨v, q, struct, view, replica, rfl⟩ | h | ⟨v, L, cmds, k, struct, view, log, entries, -, commit, rfl⟩ |
    ⟨v, n, q, struct, view, op, sender, rfl⟩ | ⟨v, L, cmds, n, k, q, struct, view, log, entries, op, commit, to, rfl⟩
  · exact .prepare ⟨struct, view, entry, commit⟩ mem
  · exact .prepareOk ⟨struct, view, op, replica⟩ mem
  · exact .commit ⟨struct, view, commit⟩ mem
  · exact .startViewChange ⟨struct, view, replica⟩ mem
  · have abs : MsgAbs ids (ids p) e M := Or.inr (Or.inr (Or.inr (Or.inr (Or.inl h))))
    obtain ⟨v, L, cmds, lnv, k, q, -, -, -, -, -, -, -, -, rfl⟩ := h
    exact .doViewChange abs mem
  · exact .startView ⟨struct, view, log, entries, commit⟩ mem
  · exact .getState ⟨struct, view, op, sender⟩ mem
  · obtain rfl := named.inj to
    exact .newState ⟨struct, view, ⟨L, log, entries⟩, op, commit⟩ mem

/-- A step of the cluster keeps it related to a reachable state of the model:
the replica that steps is matched by model steps of it (`step_refines`), the
others are unchanged, and its sends are messages of the model. -/
theorem cluster_step (depth : Nat) {ids : Vrr.Replica c → Term} {cs cs' : Cluster c} {s : Vrr.Sys c Term}
    (rel : ClusterRel (disp (depth + 2)) ids cs s) (step : ClusterStep (disp (depth + 2)) ids cs cs') :
    ∃ s', ClusterRel (disp (depth + 2)) ids cs' s' := by
  obtain ⟨p, e, r', E, delivered, stepped, rfl⟩ := step
  have handled : Handled ids p s e := by
    cases delivered with
    | message mem tag struct =>
      obtain ⟨M, abs, sent⟩ := rel.net _ _ mem _ tag struct
      exact handled_of_msg (rel.holds p).named abs sent
    | request event => exact .request event
    | getRequestNumber struct => exact .getRequestNumber struct
    | heartbeat => exact .heartbeat
    | timeout => exact .timeout
  obtain ⟨s', steps, reach', holds', sent⟩ := step_refines depth rel.reach (rel.holds p) handled stepped
  obtain ⟨grow, same⟩ := steps.frame rel.reach
  refine ⟨s', reach', fun q => ?_, ?_⟩
  · by_cases hq : q = p
    · subst hq
      simpa [Vrr.update] using holds'
    · simpa [Vrr.update, hq] using (rel.holds q).frame grow (same q hq)
  · intro to m h tag tagged struct
    rcases List.mem_append.mp h with h | h
    · obtain ⟨M, abs, mem⟩ := rel.net to m h tag tagged struct
      exact ⟨M, abs, grow M mem⟩
    · obtain ⟨E', hE, ok⟩ := sent
      rw [← list_inj hE] at ok
      exact ok to m (mem_sends h) tag tagged struct

/-- The runs of the cluster: from replicas as servers first start them (each
`fresh/3` of some configuration that names the others as the model does),
with nothing on the network, by cluster steps. -/
inductive ClusterReach (depth : Nat) (ids : Vrr.Replica c → Term) : Cluster c → Prop where
  | init {cs : Cluster c} :
      (∀ p, ∃ node reps size, Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) node reps size =
        .ok (cs.reps p)) →
      (∀ p, Named (disp (depth + 2)) ids p (cs.reps p)) → cs.net = [] → ClusterReach depth ids cs
  | step {cs cs' : Cluster c} : ClusterReach depth ids cs → ClusterStep (disp (depth + 2)) ids cs cs' →
      ClusterReach depth ids cs'

/-- The model's initial state. -/
def initSys (c : Vrr.Config) : Vrr.Sys c Term := ⟨fun _ => Vrr.initProc, []⟩

/-- Every run of the cluster is related to a reachable state of the model. -/
theorem cluster_refines {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) : ∃ s, ClusterRel (disp (depth + 2)) ids cs s := by
  induction run with
  | init fresh named empty =>
    have init : Vrr.Init (initSys c) := ⟨rfl, rfl⟩
    refine ⟨initSys c, .init init, fun p => ?_, fun to m h => by simp [empty] at h⟩
    obtain ⟨node, reps, size, ok⟩ := fresh p
    exact fresh_holds depth init ok (named p)
  | step _ step ih =>
    obtain ⟨s, rel⟩ := ih
    exact cluster_step depth rel step

/-- S1 Agreement, of the code: in every run of the cluster, the commands of the
committed entries of any two replicas are one a prefix of the other's. -/
theorem cluster_agreement {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) (p q : Vrr.Replica c) :
    ∃ (Lp Lq Ap Aq : List Term) (kp kq : Nat),
      Bound "log" (cs.reps p) (Term.list Lp) ∧ LogAbs 1 Lp Ap ∧ Bound "commit_number" (cs.reps p) (.integer kp) ∧
      Bound "log" (cs.reps q) (Term.list Lq) ∧ LogAbs 1 Lq Aq ∧ Bound "commit_number" (cs.reps q) (.integer kq) ∧
      (Ap.take kp <+: Aq.take kq ∨ Aq.take kq <+: Ap.take kp) := by
  obtain ⟨s, rel⟩ := cluster_refines run
  obtain ⟨Lp, logp, absp⟩ := (rel.holds p).abs.log
  obtain ⟨Lq, logq, absq⟩ := (rel.holds q).abs.log
  exact ⟨Lp, Lq, _, _, _, _, logp, absp, (rel.holds p).abs.commit, logq, absq, (rel.holds q).abs.commit,
    Vrr.agreement rel.reach p q⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
