module

public import Refine.Run

@[expose] public section

/-! What the view-change handlers did (§6.1): the primary-inactivity timeout
moves a replica that is not a normal primary to the next view, in status
view-change, and sends START-VIEW-CHANGE to every other replica. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

open Elixir.Vsr.Replica in
/-- With no START-VIEW-CHANGE counted and `f ≥ 1`, no DO-VIEW-CHANGE is due. -/
theorem maybe_send_dvc_idle {d : Dispatcher} {v : Term} (svcs : Bound "start_view_changes" v (Term.list []))
    (size : Bound "cluster_size" v (.integer c.n)) (one : 1 ≤ c.f) :
    «maybe_send_do_view_change/1» d v = .ok v := by
  obtain ⟨E, rfl, -⟩ := Term.getMapKeys_eq_cons size
  unfold «maybe_send_do_view_change/1»
  have hf : ((c.n : Int) - 1).tdiv 2 = c.f := by
    rw [Int.tdiv_eq_ediv_of_nonneg (by simp [Vrr.Config.n]; omega)]
    simp only [Vrr.Config.n]
    omega
  simp only [svcs, size, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«-/2_integers»,
    Erlang.erlang.«div/2_integers» _ _ (by decide : (2 : Int) ≠ 0), hf]
  have len : Erlang.erlang.«length/1» (Term.list []) = .ok (.integer ((0 : Nat) : Int)) := by
    simpa using Erlang.erlang.«length/1_list» (elements := [])
  have no : ¬ (((c.f : Nat) : Int) ≤ ((0 : Nat) : Int)) := by omega
  simp only [len, Except.ok_bind, Erlang.erlang.«>=/2_integers», no, ↓reduceIte, Term.false, Except.andAlso_false]

open Elixir.Vsr.Replica in
/-- Moving to view `w` (§6.1): the replica is in view `w`, in status
view-change, has sent no DO-VIEW-CHANGE, and has sent START-VIEW-CHANGE to
every other replica. -/
theorem start_view_change_did (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {E : List (Term × Term)} {L : List Term} {C : Term} {w : Nat}
    (named : Named (disp (depth + 2)) ids p (.map E)) (base : Base (.map E) L L.length C)
    (abs : Abs (.map E) (s.procs p)) (mem : Mem ids p (.map E) s) (effects : Bound "effects" (.map E) .nil)
    (one : 1 ≤ c.f) :
    Returns (fun v => Bound "view_number" v (.integer w) ∧ Bound "status" v (statusTerm .viewChange) ∧
      Bound "do_view_change_sent" v (boolTerm false) ∧ Bound "start_view_changes" v (Term.list []) ∧
      ∃ m, (∀ to, MsgAbs ids to m (.startViewChange w p.val)) ∧ ∀ q, q ≠ p → Has (sendTerm (ids q) m) v)
      («start_view_change/2» (disp (depth + 2)) (.map E) (.integer w)) := by
  have effects0 : Bound "effects" (.map E) (Term.list []) := effects
  unfold «start_view_change/2»
  refine Returns.bind (enter_view_eq named abs effects0 mem w).returns fun v₁ ⟨lnv, same, hlnv⟩ => ?_
  subst same hlnv
  have named₁ := (enter_named named (.integer w) (.integer ↑(entered (s.procs p) w).lastNormalView)).put
    (k := "effects") (Term.list [.atom "restart_primary_inactivity_timer"])
  have base₁ := (enter_base base (.integer w) (.integer ↑(entered (s.procs p) w).lastNormalView)).put_effects
    [.atom "restart_primary_inactivity_timer"]
  simp only [named₁.self, Except.pure_eq_ok, Except.ok_bind]
  refine Returns.bind (broadcast_has (depth + 2) base₁ named₁) fun v₂ ⟨_, keeps₂, _, has₂⟩ => ?_
  have kept : ∀ k x, k ≠ "effects" →
      Bound k (.map (Term.mapPut (.atom "effects") (Term.list [.atom "restart_primary_inactivity_timer"])
        (enterMap E (.integer w) (.integer ↑(entered (s.procs p) w).lastNormalView)))) x → Bound k v₂ x :=
    fun k x hk h => keeps₂ k (by simp [emitKeys, hk]) x h
  have svcs₂ : Bound "start_view_changes" v₂ (Term.list []) := kept _ _ (by decide) (by simp only [enterMap]; puts)
  rw [maybe_send_dvc_idle svcs₂ (kept _ _ (by decide) named₁.size) one, Returns_ok]
  refine ⟨kept _ _ (by decide) (by simp only [enterMap]; puts), kept _ _ (by decide) (by simp only [enterMap]; puts),
    kept _ _ (by decide) (by simp only [enterMap]; puts), svcs₂, _, fun to => ?_, has₂⟩
  refine Or.inr (Or.inr (Or.inr (Or.inl ⟨w, p, ?_, ?_, ?_, rfl⟩))) <;>
    simp [Bound, Term.getMapKeys_map, Term.mapLookup]

open Elixir.Vsr.Replica in
/-- The primary-inactivity timer of a replica that is not a normal primary
(§6.1): it moves to the next view. -/
theorem timeout_did (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r : Term} (holds : Holds (disp (depth + 2)) ids p r s)
    (np : ¬ ((s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum)) (one : 1 ≤ c.f) :
    Returns (fun v => Bound "view_number" v (.integer ((s.procs p).viewNum + 1)) ∧
      Bound "status" v (statusTerm .viewChange) ∧ Bound "do_view_change_sent" v (boolTerm false) ∧
      Bound "start_view_changes" v (Term.list []) ∧
      ∃ m, (∀ to, MsgAbs ids to m (.startViewChange ((s.procs p).viewNum + 1) p.val)) ∧
        ∀ q, q ≠ p → Has (sendTerm (ids q) m) v)
      («route/2» (disp (depth + 2)) (.atom "primary_inactivity_timeout") r) := by
  obtain ⟨L, C, base⟩ := holds.base
  have abs := holds.abs
  obtain ⟨E, rfl⟩ := abs.map
  rw [route_timeout]
  unfold «primary_inactivity_timeout_impl/1»
  rw [normal_primary?_eq holds.named abs, Except.ok_bind]
  have no := decide_eq_false np
  have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
  simp only [no, boolTerm, member, Except.guard_ok, Term.true, abs.view, Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«+/2_integers»]
  have cast : ((s.procs p).viewNum : Int) + 1 = (((s.procs p).viewNum + 1 : Nat) : Int) := by omega
  rw [cast]
  exact start_view_change_did depth holds.named base abs holds.mem holds.effects one

/-- A message for `q` on the code's network that is the model's `M`. -/
def OnNet (ids : Vrr.Replica c → Term) (net : List (Term × Term)) (q : Vrr.Replica c) (M : Vrr.Msg Term) : Prop :=
  ∃ m tag, (ids q, m) ∈ net ∧ tag ∈ modelled ∧ Bound "__struct__" m (.atom tag) ∧ MsgAbs ids (ids q) m M

theorem OnNet.mono {ids : Vrr.Replica c → Term} {net net' : List (Term × Term)} {q : Vrr.Replica c}
    {M : Vrr.Msg Term} (on : OnNet ids net q M) (grow : ∀ x ∈ net, x ∈ net') : OnNet ids net' q M := by
  obtain ⟨m, tag, mem, tagged, struct, abs⟩ := on
  exact ⟨m, tag, grow _ mem, tagged, struct, abs⟩

/-- The model's state of a replica the cluster holds: its fields, as the code
binds them. -/
theorem holds_view {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {s : Vrr.Sys c Term} {w : Nat} (holds : Holds d ids p r s) (h : Bound "view_number" r (.integer w)) :
    (s.procs p).viewNum = w := by
  have := bound_same holds.abs.view h
  simp only [Term.integer.injEq] at this
  omega

theorem holds_status {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {s : Vrr.Sys c Term} {st : Vrr.Status} (holds : Holds d ids p r s) (h : Bound "status" r (statusTerm st)) :
    (s.procs p).status = st :=
  statusTerm_inj (bound_same holds.abs.status h)

theorem holds_dvc {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {s : Vrr.Sys c Term} {b : Bool} (holds : Holds d ids p r s) (h : Bound "do_view_change_sent" r (boolTerm b)) :
    (s.procs p).dvcSent = b :=
  boolTerm_inj (bound_same holds.abs.dvc h)

/-- A modelled message names a modelled struct. -/
theorem MsgAbs.tagged {ids : Vrr.Replica c → Term} {to m : Term} {M : Vrr.Msg Term} (abs : MsgAbs ids to m M) :
    ∃ tag ∈ modelled, Bound "__struct__" m (.atom tag) := by
  rcases abs with ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, h, -⟩ | ⟨_, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩ |
    ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩ <;> exact ⟨_, by simp [modelled], h⟩

/-- A send among a step's effects of a modelled message puts it on the
cluster's network. -/
theorem OnNet.of_effect {ids : Vrr.Replica c → Term} {cs : Cluster c} {p q : Vrr.Replica c} {r' m : Term}
    {E : List Term} {M : Vrr.Msg Term} (mem : sendTerm (ids q) m ∈ E) (abs : MsgAbs ids (ids q) m M) :
    OnNet ids (afterStep cs p r' E).net q M := by
  obtain ⟨tag, tagged, struct⟩ := abs.tagged
  exact ⟨m, tag, List.mem_append_right _ (sendTerm_sends mem), tagged, struct, abs⟩

/-- A replica of the cluster that is not a normal primary times out (§6.1): it
moves to the next view, in status view-change, having sent no DO-VIEW-CHANGE,
and START-VIEW-CHANGE for the view is on the network for every other replica. -/
theorem take_timeout (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} (live : LiveRel depth ids cs s)
    (np : ¬ ((s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum)) (one : 1 ≤ c.f) :
    ∃ r' E, Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) (.atom "primary_inactivity_timeout") =
        .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧
        (s'.procs p).viewNum = (s.procs p).viewNum + 1 ∧ (s'.procs p).status = .viewChange ∧
        (s'.procs p).dvcSent = false ∧ Bound "start_view_changes" r' (Term.list []) ∧
        (∀ q, q ≠ p → s'.procs q = s.procs q) ∧
        ∀ q, q ≠ p → OnNet ids (afterStep cs p r' E).net q (.startViewChange ((s.procs p).viewNum + 1) p.val) := by
  have holds := live.rel.holds p
  have clean : Clean (.atom "primary_inactivity_timeout") :=
    ⟨fun _ _ _ event => by have := event.struct; simp [Bound, Term.getMapKeys] at this,
      fun h => by simp [Bound, Term.getMapKeys] at h⟩
  have post : Yields (Post (Asked (.atom "primary_inactivity_timeout")) ids p (cs.reps p) s)
      (Elixir.Vsr.Replica.«route/2» (disp (depth + 2)) (.atom "primary_inactivity_timeout") (cs.reps p)) := by
    obtain ⟨L, C, base⟩ := holds.base
    rw [route_timeout]
    exact timeout_post depth holds.named base holds.abs holds.mem holds.effects
  obtain ⟨r', E, stepped, s', live', steps, v, ⟨view, status, dvc, svcs, m, abs, has⟩, carry, emitted⟩ :=
    take_did depth live .timeout clean (post.and_returns (timeout_did depth holds np one))
  have holds' : Holds (disp (depth + 2)) ids p r' s' := by
    simpa [afterStep, Vrr.update] using live'.rel.holds p
  exact ⟨r', E, stepped, s', live', holds_view holds' (carry _ (by decide) (by decide) _ view),
    holds_status holds' (carry _ (by decide) (by decide) _ status),
    holds_dvc holds' (carry _ (by decide) (by decide) _ dvc), carry _ (by decide) (by decide) _ svcs,
    fun q hq => (steps.frame live.rel.reach).2 q hq,
    fun q hq => OnNet.of_effect (emitted _ (has q hq)) (abs _)⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
