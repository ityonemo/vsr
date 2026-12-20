module

public import Refine.Restart
public import Vrr.Liveness

@[expose] public section

/-! A cluster of `Vsr.Replica`s refines the model: every run of the code's
replicas, from a clean start, delivering messages from a network that never
forgets them, and crashing and restarting from their disks at any point, is
matched by a run of `Vrr`. The model's safety, such as Agreement (S1), then
holds of the code. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop}

/-- The code's cluster: for each of the model's replicas, the configuration
`{node_id, replicas, cluster_size}` a server starts it with, the replica, and
its disk; the network, the sends `{to, message}` so far; and what the clients
have received, the replies `{client, message}` so far. A message stays on the
network once delivered, as in the model, so it may be delivered again or
never. -/
structure Cluster (c : Vrr.Config) where
  cfg : Vrr.Replica c → Term × Term × Term
  reps : Vrr.Replica c → Term
  disks : Vrr.Replica c → Disk
  net : List (Term × Term)
  replies : List (Term × Term)

/-- The replica a server of the configuration `cfg` restarts from the disk
`k`: `reboot/5`, as `VsrServer.init/1` restores it. -/
def Reboots (d : Dispatcher) (cfg : Term × Term × Term) (k : Disk) (r : Term) : Prop :=
  Elixir.Vsr.Laws.ReplicaProperties.«reboot/5» d cfg.1 cfg.2.1 cfg.2.2 (Term.list k.log) k.durable = .ok r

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

/-- The replies among a step's effects. -/
def replies (E : List Term) : List (Term × Term) :=
  E.filterMap fun x => match x with
    | .tuple ⟨[.atom "reply", client, m]⟩ => some (client, m)
    | _ => none

theorem mem_replies {E : List Term} {client m : Term} (h : (client, m) ∈ replies E) :
    Term.tuple #[.atom "reply", client, m] ∈ E := by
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

/-- A step of the cluster. `VsrServer` carries out a step's effects in order:
its write to disk, then its sends and replies. -/
inductive ClusterStep (d : Dispatcher) (ids : Vrr.Replica c → Term) : Cluster c → Cluster c → Prop where
  /-- A replica takes an event and carries out its effects: its write reaches
  its disk, its sends join the network, its replies reach their clients. -/
  | step {cs : Cluster c} {p : Vrr.Replica c} {e r' : Term} {E : List Term} :
      Delivered ids p cs.net e →
      Elixir.Vsr.Replica.«step/2» d (cs.reps p) e = .ok (.tuple #[r', Term.list E]) →
      ClusterStep d ids cs
        ⟨cs.cfg, Vrr.update cs.reps p r', Vrr.update cs.disks p ((cs.disks p).write E), cs.net ++ sends E,
          cs.replies ++ replies E⟩
  /-- A replica takes an event, crashes after the first `i` of its effects,
  and restarts from its disk. -/
  | crash {cs : Cluster c} {p : Vrr.Replica c} {e r' r'' : Term} {E : List Term} (i : Nat) :
      Delivered ids p cs.net e →
      Elixir.Vsr.Replica.«step/2» d (cs.reps p) e = .ok (.tuple #[r', Term.list E]) →
      Reboots d (cs.cfg p) ((cs.disks p).write (E.take i)) r'' →
      ClusterStep d ids cs
        ⟨cs.cfg, Vrr.update cs.reps p r'', Vrr.update cs.disks p ((cs.disks p).write (E.take i)),
          cs.net ++ sends (E.take i), cs.replies ++ replies (E.take i)⟩
  /-- A replica crashes between events, or as a step raises, and restarts
  from its disk. -/
  | restart {cs : Cluster c} {p : Vrr.Replica c} {r'' : Term} :
      Reboots d (cs.cfg p) (cs.disks p) r'' →
      ClusterStep d ids cs ⟨cs.cfg, Vrr.update cs.reps p r'', cs.disks, cs.net, cs.replies⟩

/-- Every modelled message on the code's network is one of the model's. -/
def NetOk (ids : Vrr.Replica c → Term) (net : List (Term × Term)) (msgs : List (Vrr.Msg Term)) : Prop :=
  ∀ to m, (to, m) ∈ net → ∀ tag ∈ modelled, Bound "__struct__" m (.atom tag) →
    ∃ M, MsgAbs ids to m M ∧ M ∈ msgs

/-- The cluster `cs` and the model's state `s`: `s` is reachable, every
replica holds of it and its disk holds the replica, each configuration
starts a replica that names the others as the model does, the model's
network has every message of the code's, and every REPLY a client has
received answers its request in the committed commands of a replica. -/
structure ClusterRel (d : Dispatcher) (ids : Vrr.Replica c → Term) (cs : Cluster c) (s : Vrr.Sys c Term) :
    Prop where
  reach : Vrr.Reachable s
  holds : ∀ p, Holds d ids p (cs.reps p) s
  disk : ∀ p, DiskOf (cs.reps p) (cs.disks p)
  born : ∀ p, ∃ r₀, Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» d (cs.cfg p).1 (cs.cfg p).2.1 (cs.cfg p).2.2 =
    .ok r₀ ∧ Named d ids p r₀
  net : NetOk ids cs.net s.msgs
  answered : ∀ client m, (client, m) ∈ cs.replies → Bound "__struct__" m (.atom "Elixir.Vsr.Message.Reply") →
    ∃ q, Answers client m (Vrr.committed (s.procs q))

/-- Steps keep every replica's committed commands a prefix of its later ones
(M2). -/
theorem Steps.committed {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} (steps : Steps A p s s')
    (reach : Vrr.Reachable s) : ∀ q, Vrr.committed (s.procs q) <+: Vrr.committed (s'.procs q) := by
  induction steps with
  | refl => exact fun _ => List.prefix_refl _
  | step step _ _ ih =>
    intro q
    exact ((Vrr.monotone reach ⟨_, Or.inl step⟩ q).2.2).trans (ih (.step reach ⟨_, Or.inl step⟩) q)

/-- Steps of `p` only add messages, and change only `p`. -/
theorem Steps.frame {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} (steps : Steps A p s s') (reach : Vrr.Reachable s) :
    (∀ M ∈ s.msgs, M ∈ s'.msgs) ∧ ∀ q, q ≠ p → s'.procs q = s.procs q := by
  induction steps with
  | refl => exact ⟨fun _ h => h, fun _ _ => rfl⟩
  | step step _ _ ih =>
    obtain ⟨grow, same⟩ := Vrr.step_frame reach step
    obtain ⟨grow', same'⟩ := ih (.step reach ⟨_, Or.inl step⟩)
    exact ⟨fun M h => grow' M (grow M h), fun q hq => (same' q hq).trans (same q hq)⟩

/-- What a replica holds of a state, it holds of a later one in which it is
unchanged. -/
theorem Holds.frame {d : Dispatcher} {ids : Vrr.Replica c → Term} {q : Vrr.Replica c} {r : Term}
    {s s' : Vrr.Sys c Term} (holds : Holds d ids q r s) (grow : ∀ M ∈ s.msgs, M ∈ s'.msgs)
    (same : s'.procs q = s.procs q) : Holds d ids q r s' :=
  ⟨same ▸ holds.abs, holds.mem.mono (by rw [same]) grow, holds.named, holds.base, holds.effects, holds.write⟩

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

/-- The cluster with `p` replaced by `r` and its disk by `k`, after the sends
`X` and the replies `Y`, is related to `s'`, reached from `s` by steps of `p`,
if `p` holds of `s'`, `k` holds `r`, `s'` has the sends, and the replies
answer their requests in `p`'s committed commands. -/
theorem cluster_rel_update {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s s' : Vrr.Sys c Term}
    {p : Vrr.Replica c} {r : Term} {k : Disk} {X : List (Term × Term)}
    (rel : ClusterRel d ids cs s) (steps : Steps A p s s') (reach' : Vrr.Reachable s')
    (holds' : Holds d ids p r s') (disk' : DiskOf r k)
    (sent : ∀ to m, (to, m) ∈ X → ∀ tag ∈ modelled, Bound "__struct__" m (.atom tag) →
      ∃ M, MsgAbs ids to m M ∧ M ∈ s'.msgs) {Y : List (Term × Term)}
    (answered : ∀ client m, (client, m) ∈ Y → Bound "__struct__" m (.atom "Elixir.Vsr.Message.Reply") →
      Answers client m (Vrr.committed (s'.procs p))) :
    ClusterRel d ids ⟨cs.cfg, Vrr.update cs.reps p r, Vrr.update cs.disks p k, cs.net ++ X, cs.replies ++ Y⟩ s' := by
  obtain ⟨grow, same⟩ := steps.frame rel.reach
  refine ⟨reach', fun q => ?_, fun q => ?_, rel.born, ?_, fun client m h struct => ?_⟩
  · by_cases hq : q = p
    · subst hq
      simpa [Vrr.update] using holds'
    · simpa [Vrr.update, hq] using (rel.holds q).frame grow (same q hq)
  · by_cases hq : q = p
    · subst hq
      simpa [Vrr.update] using disk'
    · simpa [Vrr.update, hq] using rel.disk q
  · intro to m h tag tagged struct
    rcases List.mem_append.mp h with h | h
    · obtain ⟨M, abs, mem⟩ := rel.net to m h tag tagged struct
      exact ⟨M, abs, grow M mem⟩
    · exact sent to m h tag tagged struct
  · rcases List.mem_append.mp h with h | h
    · obtain ⟨q, answers⟩ := rel.answered client m h struct
      exact ⟨q, answers.mono (steps.committed rel.reach q)⟩
    · exact ⟨p, answered client m h struct⟩

/-- A step of the cluster keeps it related to a reachable state of the model.
A replica that takes an event is matched by model steps of it
(`step_refines`), the others are unchanged, and its sends are messages of the
model; its one write keeps its disk holding it. A replica that restarts holds
of the state its disk holds (`reboot_holds`): crashed before the write of its
step, of the state before the step, with none of its sends; after it, of the
state after the step, with some of its sends. -/
theorem cluster_step (depth : Nat) {ids : Vrr.Replica c → Term} {cs cs' : Cluster c} {s : Vrr.Sys c Term}
    (rel : ClusterRel (disp (depth + 2)) ids cs s) (step : ClusterStep (disp (depth + 2)) ids cs cs') :
    ∃ s', ClusterRel (disp (depth + 2)) ids cs' s' ∧ ∃ p e, Steps (Asked e) p s s' := by
  have handled : ∀ {p : Vrr.Replica c} {e : Term}, Delivered ids p cs.net e → Handled ids p s e := by
    intro p e delivered
    cases delivered with
    | message mem tag struct =>
      obtain ⟨M, abs, sent⟩ := rel.net _ _ mem _ tag struct
      exact handled_of_msg (rel.holds p).named abs sent
    | request event => exact .request event
    | getRequestNumber struct => exact .getRequestNumber struct
    | heartbeat => exact .heartbeat
    | timeout => exact .timeout
  cases step with
  | step delivered stepped =>
    obtain ⟨s', steps, reach', holds', ⟨E', hE, ok, answers⟩, ⟨E'', hE', disk⟩⟩ :=
      step_refines depth rel.reach (rel.holds _) (handled delivered) stepped
    obtain rfl := list_inj hE
    obtain rfl := list_inj hE'
    exact ⟨s', cluster_rel_update rel steps reach' holds' (disk _ (rel.disk _)).1
      (fun to m h => ok to m (mem_sends h)) (fun client m h => answers client m (mem_replies h)), _, _, steps⟩
  | crash i delivered stepped rebooted =>
    obtain ⟨s', steps, reach', holds', ⟨E', hE, ok, answers⟩, ⟨E'', hE', disk⟩⟩ :=
      step_refines depth rel.reach (rel.holds _) (handled delivered) stepped
    obtain rfl := list_inj hE
    obtain rfl := list_inj hE'
    obtain ⟨r₀, fresh, named₀⟩ := rel.born _
    rcases Nat.eq_zero_or_pos i with rfl | pos
    · obtain ⟨holds'', disk''⟩ := reboot_holds depth rel.reach fresh named₀ (rel.holds _) (rel.disk _) rebooted
      exact ⟨s, cluster_rel_update (A := fun _ => False) rel .refl rel.reach holds'' disk'' (fun to m h => by simp [sends] at h)
        (fun client m h => by simp [replies] at h), ⟨0, c.n_pos⟩, .atom "nil", .refl⟩
    · obtain ⟨written, part⟩ := disk _ (rel.disk _)
      have rebooted' := rebooted
      unfold Reboots at rebooted'
      rw [part i pos] at rebooted'
      obtain ⟨holds'', disk''⟩ := reboot_holds depth reach' fresh named₀ holds' written rebooted'
      rw [part i pos]
      exact ⟨s', cluster_rel_update rel steps reach' holds'' disk''
        (fun to m h => ok to m (List.mem_of_mem_take (mem_sends h)))
        (fun client m h => answers client m (List.mem_of_mem_take (mem_replies h))), _, _, steps⟩
  | restart rebooted =>
    obtain ⟨r₀, fresh, named₀⟩ := rel.born _
    obtain ⟨holds'', disk''⟩ := reboot_holds depth rel.reach fresh named₀ (rel.holds _) (rel.disk _) rebooted
    have rel' := cluster_rel_update (A := fun _ => False) (X := []) (Y := []) rel .refl rel.reach holds'' disk''
      (fun to m h => by simp at h) fun client m h => by simp at h
    have same : ∀ {p : Vrr.Replica c}, Vrr.update cs.disks p (cs.disks p) = cs.disks := by
      intro p; funext q; by_cases hq : q = p <;> simp [Vrr.update, hq]
    exact ⟨s, by simpa [same] using rel', ⟨0, c.n_pos⟩, .atom "nil", .refl⟩

/-- The runs of the cluster: from replicas as servers first start them (each
`fresh/3` of its configuration, which names the others as the model does),
with empty disks, nothing on the network and no replies, by cluster steps. -/
inductive ClusterReach (depth : Nat) (ids : Vrr.Replica c → Term) : Cluster c → Prop where
  | init {cs : Cluster c} :
      (∀ p, Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) (cs.cfg p).1 (cs.cfg p).2.1
        (cs.cfg p).2.2 = .ok (cs.reps p)) →
      (∀ p, Named (disp (depth + 2)) ids p (cs.reps p)) → (∀ p, cs.disks p = ⟨.atom "nil", []⟩) →
      cs.net = [] → cs.replies = [] → ClusterReach depth ids cs
  | step {cs cs' : Cluster c} : ClusterReach depth ids cs → ClusterStep (disp (depth + 2)) ids cs cs' →
      ClusterReach depth ids cs'

/-- The model's initial state. -/
def initSys (c : Vrr.Config) : Vrr.Sys c Term := ⟨fun _ => Vrr.initProc, []⟩

/-- Every run of the cluster is related to a reachable state of the model. -/
theorem cluster_refines {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) : ∃ s, ClusterRel (disp (depth + 2)) ids cs s := by
  induction run with
  | init fresh named disks empty none =>
    have init : Vrr.Init (initSys c) := ⟨rfl, rfl⟩
    refine ⟨initSys c, .init init, fun p => fresh_holds depth (.of_init init p) (fresh p) (named p),
      fun p => ?_, fun p => ⟨_, fresh p, named p⟩, fun to m h => by simp [empty] at h,
      fun client m h => by simp [none] at h⟩
    obtain ⟨log, initial⟩ := fresh_disk depth (fresh p)
    rw [disks p]
    exact ⟨log, Or.inl ⟨rfl, rfl, initial⟩⟩
  | step _ step ih =>
    obtain ⟨s, rel⟩ := ih
    obtain ⟨s', rel', -⟩ := cluster_step depth rel step
    exact ⟨s', rel'⟩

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

/-- Of the replicas of a reachable state, one has the longest committed
commands, of which every replica's are a prefix (S1). -/
theorem longest_committed {s : Vrr.Sys c Term} (reach : Vrr.Reachable s) :
    ∃ q₀, ∀ q, Vrr.committed (s.procs q) <+: Vrr.committed (s.procs q₀) := by
  have agree := Vrr.agreement reach
  have among : ∀ l : List (Vrr.Replica c), ∃ q₀ : Vrr.Replica c,
      ∀ q ∈ l, Vrr.committed (s.procs q) <+: Vrr.committed (s.procs q₀) := by
    intro l
    induction l with
    | nil => exact ⟨⟨0, c.n_pos⟩, by simp⟩
    | cons q rest ih =>
      obtain ⟨q₁, h₁⟩ := ih
      rcases agree q q₁ with h | h
      · refine ⟨q₁, fun q' hq' => ?_⟩
        rcases List.mem_cons.mp hq' with rfl | hq'
        · exact h
        · exact h₁ q' hq'
      · refine ⟨q, fun q' hq' => ?_⟩
        rcases List.mem_cons.mp hq' with rfl | hq'
        · exact List.prefix_refl _
        · exact (h₁ q' hq').trans h
  obtain ⟨q₀, h⟩ := among (List.finRange c.n)
  exact ⟨q₀, fun q => h q (List.mem_finRange q)⟩

/-- What the clients see, of the code: in every run of the cluster there is
one sequence of commands `G`, of which every replica's committed commands are
a prefix (S1), and every REPLY a client has received carries the result of
its request at its place in `G`: what the state machine, run from its initial
state over the commands before it, returns for it (§4, §5.4). -/
theorem cluster_replies {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : ClusterReach depth ids cs) :
    ∃ G : List Term,
      (∀ p, ∃ (L A : List Term) (k : Nat), Bound "log" (cs.reps p) (Term.list L) ∧ LogAbs 1 L A ∧
        Bound "commit_number" (cs.reps p) (.integer k) ∧ A.take k <+: G) ∧
      ∀ client m, (client, m) ∈ cs.replies → Bound "__struct__" m (.atom "Elixir.Vsr.Message.Reply") →
        Answers client m G := by
  obtain ⟨s, rel⟩ := cluster_refines run
  obtain ⟨q₀, longest⟩ := longest_committed rel.reach
  refine ⟨Vrr.committed (s.procs q₀), fun p => ?_, fun client m h struct => ?_⟩
  · obtain ⟨L, log, abs⟩ := (rel.holds p).abs.log
    exact ⟨L, _, _, log, abs, (rel.holds p).abs.commit, longest p⟩
  · obtain ⟨q, answers⟩ := rel.answered client m h struct
    exact answers.mono (longest q)

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
