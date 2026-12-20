module

public import Refine.Did

@[expose] public section

/-! Runs of the cluster in which every event a replica takes is clean: every
request asks for an operation `Vsr.LawKv` executes, and every
GET-REQUEST-NUMBER names its client. In such a run every command of the
model is one `Vsr.LawKv` executes, so every replica takes any event the
refinement handles (`step_live`), and what its handler did reaches the
cluster (`take_did`). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- The cluster after `p` steps to `r'` with the effects `E`, all carried out:
its write reaches its disk, its sends join the network, its replies reach
their clients. -/
abbrev afterStep (cs : Cluster c) (p : Vrr.Replica c) (r' : Term) (E : List Term) : Cluster c :=
  ⟨cs.cfg, Vrr.update cs.reps p r', Vrr.update cs.disks p ((cs.disks p).write E), cs.net ++ sends E,
    cs.replies ++ replies E⟩

/-- A step of the cluster on a clean event, or a restart. -/
inductive CleanStep (d : Dispatcher) (ids : Vrr.Replica c → Term) : Cluster c → Cluster c → Prop where
  | step {cs : Cluster c} {p : Vrr.Replica c} {e r' : Term} {E : List Term} : Clean e →
      Delivered ids p cs.net e →
      Elixir.Vsr.Replica.«step/2» d (cs.reps p) e = .ok (.tuple #[r', Term.list E]) →
      CleanStep d ids cs (afterStep cs p r' E)
  | crash {cs : Cluster c} {p : Vrr.Replica c} {e r' r'' : Term} {E : List Term} (i : Nat) : Clean e →
      Delivered ids p cs.net e →
      Elixir.Vsr.Replica.«step/2» d (cs.reps p) e = .ok (.tuple #[r', Term.list E]) →
      Reboots d (cs.cfg p) ((cs.disks p).write (E.take i)) r'' →
      CleanStep d ids cs
        ⟨cs.cfg, Vrr.update cs.reps p r'', Vrr.update cs.disks p ((cs.disks p).write (E.take i)),
          cs.net ++ sends (E.take i), cs.replies ++ replies (E.take i)⟩
  | restart {cs : Cluster c} {p : Vrr.Replica c} {r'' : Term} :
      Reboots d (cs.cfg p) (cs.disks p) r'' →
      CleanStep d ids cs ⟨cs.cfg, Vrr.update cs.reps p r'', cs.disks, cs.net, cs.replies⟩

theorem CleanStep.cluster {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs cs' : Cluster c} :
    CleanStep d ids cs cs' → ClusterStep d ids cs cs'
  | .step _ delivered stepped => .step delivered stepped
  | .crash i _ delivered stepped rebooted => .crash i delivered stepped rebooted
  | .restart rebooted => .restart rebooted

/-- The runs of the cluster whose events are all clean. -/
inductive CleanReach (depth : Nat) (ids : Vrr.Replica c → Term) : Cluster c → Prop where
  | init {cs : Cluster c} :
      (∀ p, Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) (cs.cfg p).1 (cs.cfg p).2.1
        (cs.cfg p).2.2 = .ok (cs.reps p)) →
      (∀ p, Named (disp (depth + 2)) ids p (cs.reps p)) → (∀ p, cs.disks p = ⟨.atom "nil", []⟩) →
      cs.net = [] → cs.replies = [] → CleanReach depth ids cs
  | step {cs cs' : Cluster c} : CleanReach depth ids cs → CleanStep (disp (depth + 2)) ids cs cs' →
      CleanReach depth ids cs'

theorem CleanReach.cluster {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c} :
    CleanReach depth ids cs → ClusterReach depth ids cs
  | .init fresh named disks empty quiet => .init fresh named disks empty quiet
  | .step run next => .step run.cluster next.cluster

/-- The cluster `cs` and the model's state `s`, every command of which is one
`Vsr.LawKv` executes. -/
structure LiveRel (depth : Nat) (ids : Vrr.Replica c → Term) (cs : Cluster c) (s : Vrr.Sys c Term) : Prop where
  rel : ClusterRel (disp (depth + 2)) ids cs s
  good : Vrr.CmdsOk CmdGood s

/-- Steps on a clean event bring in only commands `Vsr.LawKv` executes. -/
theorem Steps.good {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {e : Term} (steps : Steps (Asked e) p s s')
    (clean : Clean e) (good : Vrr.CmdsOk CmdGood s) : Vrr.CmdsOk CmdGood s' := by
  induction steps with
  | refl => exact good
  | step _ cf _ ih =>
    exact ih (cf CmdGood good fun x ⟨client, op, q, event, eq⟩ => ⟨client, q, op, eq, clean.1 _ _ _ event⟩)

/-- An event delivered to `p` is one the model handles. -/
theorem handled_of_delivered {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {e : Term} (rel : ClusterRel d ids cs s) (delivered : Delivered ids p cs.net e) :
    Handled ids p s e := by
  cases delivered with
  | message mem tag struct =>
    obtain ⟨M, abs, sent⟩ := rel.net _ _ mem _ tag struct
    exact handled_of_msg (rel.holds p).named abs sent
  | request event => exact .request event
  | getRequestNumber struct => exact .getRequestNumber struct
  | heartbeat => exact .heartbeat
  | timeout => exact .timeout

/-- A step of `p` on a delivered event, its effects all carried out, keeps
the cluster related to a state of the model, reached by steps of `p`. -/
theorem step_rel (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {e r' : Term} {E : List Term} (rel : ClusterRel (disp (depth + 2)) ids cs s)
    (delivered : Delivered ids p cs.net e)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E])) :
    ∃ s', ClusterRel (disp (depth + 2)) ids (afterStep cs p r' E) s' ∧ Steps (Asked e) p s s' := by
  obtain ⟨s', steps, reach', holds', ⟨E', hE, ok, answers⟩, ⟨E'', hE', disk⟩⟩ :=
    step_refines depth rel.reach (rel.holds _) (handled_of_delivered rel delivered) stepped
  obtain rfl := list_inj hE
  obtain rfl := list_inj hE'
  exact ⟨s', cluster_rel_update rel steps reach' holds' (disk _ (rel.disk _)).1
    (fun to m h => ok to m (mem_sends h)) (fun client m h => answers client m (mem_replies h)), steps⟩

/-- A clean step keeps the cluster related to a state of the model all of
whose commands `Vsr.LawKv` executes. -/
theorem clean_step (depth : Nat) {ids : Vrr.Replica c → Term} {cs cs' : Cluster c} {s : Vrr.Sys c Term}
    (live : LiveRel depth ids cs s) (step : CleanStep (disp (depth + 2)) ids cs cs') :
    ∃ s', LiveRel depth ids cs' s' := by
  have rel := live.rel
  cases step with
  | step clean delivered stepped =>
    obtain ⟨s', rel', steps⟩ := step_rel depth rel delivered stepped
    exact ⟨s', rel', steps.good clean live.good⟩
  | crash i clean delivered stepped rebooted =>
    obtain ⟨s', steps, reach', holds', ⟨E', hE, ok, answers⟩, ⟨E'', hE', disk⟩⟩ :=
      step_refines depth rel.reach (rel.holds _) (handled_of_delivered rel delivered) stepped
    obtain rfl := list_inj hE
    obtain rfl := list_inj hE'
    obtain ⟨r₀, fresh, named₀⟩ := rel.born _
    rcases Nat.eq_zero_or_pos i with rfl | pos
    · obtain ⟨holds'', disk''⟩ := reboot_holds depth rel.reach fresh named₀ (rel.holds _) (rel.disk _) rebooted
      exact ⟨s, cluster_rel_update (A := fun _ => False) rel .refl rel.reach holds'' disk''
        (fun to m h => by simp [sends] at h) (fun client m h => by simp [replies] at h), live.good⟩
    · obtain ⟨written, part⟩ := disk _ (rel.disk _)
      have rebooted' := rebooted
      unfold Reboots at rebooted'
      rw [part i pos] at rebooted'
      obtain ⟨holds'', disk''⟩ := reboot_holds depth reach' fresh named₀ holds' written rebooted'
      rw [part i pos]
      exact ⟨s', cluster_rel_update rel steps reach' holds'' disk''
        (fun to m h => ok to m (List.mem_of_mem_take (mem_sends h)))
        (fun client m h => answers client m (List.mem_of_mem_take (mem_replies h))), steps.good clean live.good⟩
  | restart rebooted =>
    obtain ⟨r₀, fresh, named₀⟩ := rel.born _
    obtain ⟨holds'', disk''⟩ := reboot_holds depth rel.reach fresh named₀ (rel.holds _) (rel.disk _) rebooted
    have rel' := cluster_rel_update (A := fun _ => False) (X := []) (Y := []) rel .refl rel.reach holds'' disk''
      (fun to m h => by simp at h) fun client m h => by simp at h
    have same : ∀ {p : Vrr.Replica c}, Vrr.update cs.disks p (cs.disks p) = cs.disks := by
      intro p; funext q; by_cases hq : q = p <;> simp [Vrr.update, hq]
    exact ⟨s, by simpa [same] using rel', live.good⟩

/-- Every clean run of the cluster is related to a state of the model all of
whose commands `Vsr.LawKv` executes. -/
theorem clean_refines {depth : Nat} {ids : Vrr.Replica c → Term} {cs : Cluster c}
    (run : CleanReach depth ids cs) : ∃ s, LiveRel depth ids cs s := by
  induction run with
  | init fresh named disks empty none =>
    obtain ⟨s, rel⟩ := cluster_refines (ClusterReach.init (depth := depth) (ids := ids) fresh named disks empty none)
    have init : Vrr.Init (initSys c) := ⟨rfl, rfl⟩
    refine ⟨initSys c, ?_, Vrr.CmdsOk.init init⟩
    refine ⟨.init init, fun p => fresh_holds depth (.of_init init p) (fresh p) (named p), fun p => ?_,
      fun p => ⟨_, fresh p, named p⟩, fun to m h => by simp [empty] at h, fun client m h => by simp [none] at h⟩
    obtain ⟨log, initial⟩ := fresh_disk depth (fresh p)
    rw [disks p]
    exact ⟨log, Or.inl ⟨rfl, rfl, initial⟩⟩
  | step _ step ih =>
    obtain ⟨s, live⟩ := ih
    exact clean_step depth live step

/-- The fields of the model's state of a replica, all but its recovery nonce. -/
def SameFields (ps ps' : Vrr.ProcState Term) : Prop :=
  ps'.viewNum = ps.viewNum ∧ ps'.status = ps.status ∧ ps'.log = ps.log ∧ ps'.commitNum = ps.commitNum ∧
    ps'.lastNormalView = ps.lastNormalView ∧ ps'.dvcSent = ps.dvcSent

/-- Two replicas that bind the same fields have the same state of the model. -/
theorem same_fields {v v' : Term} {ps ps' : Vrr.ProcState Term} (abs : Abs v ps) (abs' : Abs v' ps')
    (carry : ∀ k, k ≠ "effects" → k ≠ "log_write" → ∀ x, Bound k v x → Bound k v' x) : SameFields ps ps' := by
  have nat : ∀ {k : String} {a b : Nat}, k ≠ "effects" → k ≠ "log_write" → Bound k v (.integer a) →
      Bound k v' (.integer b) → b = a := fun h₁ h₂ ha hb => by
    have := bound_same (carry _ h₁ h₂ _ ha) hb
    simp only [Term.integer.injEq] at this
    omega
  obtain ⟨L, log, logAbs⟩ := abs.log
  obtain ⟨L', log', logAbs'⟩ := abs'.log
  have hL := list_inj (bound_same (carry _ (by decide) (by decide) _ log) log')
  subst hL
  exact ⟨nat (by decide) (by decide) abs.view abs'.view,
    statusTerm_inj (bound_same (carry _ (by decide) (by decide) _ abs.status) abs'.status).symm,
    LogAbs.unique logAbs' logAbs, nat (by decide) (by decide) abs.commit abs'.commit,
    nat (by decide) (by decide) abs.lnv abs'.lnv,
    boolTerm_inj (bound_same (carry _ (by decide) (by decide) _ abs.dvc) abs'.dvc).symm⟩

/-- The keys a step resets: what the step leaves for its server to carry out. -/
def Carry (v r' : Term) : Prop := ∀ k, k ≠ "effects" → k ≠ "log_write" → ∀ x, Bound k v x → Bound k r' x

theorem sendTerm_sends {E : List Term} {to m : Term} (h : sendTerm to m ∈ E) : (to, m) ∈ sends E :=
  List.mem_filterMap.mpr ⟨_, h, rfl⟩

/-- A replica takes a clean event delivered to it: the step returns, and the
cluster, the step's effects carried out, is related to a state of the model
reached by steps of the replica. What its handler left, `K`, reaches the
cluster: the replica keeps every key but those its server carries out, and
every effect it emitted is carried out. -/
theorem take_did (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {e : Term} (live : LiveRel depth ids cs s) (delivered : Delivered ids p cs.net e)
    (clean : Clean e) {K : Term → Prop}
    (route : Yields (fun v => Post (Asked e) ids p (cs.reps p) s v ∧ K v)
      (Elixir.Vsr.Replica.«route/2» (disp (depth + 2)) e (cs.reps p))) :
    ∃ r' E, Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ Steps (Asked e) p s s' ∧
        ∃ v, K v ∧ Carry v r' ∧ ∀ x, Has x v → x ∈ E := by
  have holds := live.rel.holds p
  obtain ⟨out, stepped, r₁, e₁, rfl, -, -, -, -, ⟨E, rfl, -⟩, -⟩ :=
    (step_live depth live.rel.reach holds (handled_of_delivered live.rel delivered) live.good clean).elim
  obtain ⟨s', rel', steps⟩ := step_rel depth live.rel delivered stepped
  obtain ⟨v, routed, ⟨s'', -, abs, -, fixed, Lf, effects, -⟩, facts⟩ := route.elim
  obtain ⟨L₀, log₀, -⟩ := holds.abs.log
  obtain ⟨W, write⟩ := fixed.write ⟨⟨L₀, log₀⟩, holds.write⟩
  obtain ⟨carry, E', hE', mem⟩ := step_reset holds.abs stepped routed abs effects write
  obtain rfl := list_inj hE'
  refine ⟨r₁, E, stepped, s', ⟨rel', steps.good clean live.good⟩, steps, v, facts, carry, fun x ⟨L, hL, hx⟩ => ?_⟩
  exact mem x (list_inj (bound_same hL effects) ▸ hx)

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
