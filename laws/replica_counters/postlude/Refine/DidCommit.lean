module

public import Refine.DidStart

@[expose] public section

/-! What the heartbeat and COMMIT did (§5.1, §7): a normal primary's
heartbeat sends COMMIT to every other replica; a normal replica that takes a
COMMIT of a later view moves to that view, in view change. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

open Elixir.Vsr.Replica in
/-- A normal primary's heartbeat (§5.1): it sends COMMIT of its view and
commit-number to every other replica. -/
theorem heartbeat_did (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r : Term} {L : List Term} {O : Int} {C : Term} (named : Named (disp depth) ids p r)
    (base : Base r L O C) (abs : Abs r (s.procs p))
    (np : (s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum) :
    Returns (fun v => ∃ m, (∀ to, MsgAbs ids to m (.commit (s.procs p).viewNum (s.procs p).commitNum)) ∧
      ∀ q, q ≠ p → Has (sendTerm (ids q) m) v) («heartbeat_tick_impl/1» (disp depth) r) := by
  unfold «heartbeat_tick_impl/1»
  rw [normal_primary?_eq named abs, Except.ok_bind]
  have yes := decide_eq_true np
  have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
  simp only [yes, boolTerm, member, Except.guard_ok]
  split
  · rename_i h; simp at h
  obtain ⟨E, rfl⟩ := abs.map
  simp only [abs.view, abs.commit, Except.pure_eq_ok, Except.ok_bind]
  refine Returns.bind (broadcast_has depth base named) fun v' ⟨base', _, _, has⟩ => ?_
  obtain ⟨E', rfl⟩ := base'.map
  obtain ⟨Lf, effects'⟩ := base'.effects
  refine (emit_grows effects' _).mono fun v'' ⟨grows, _⟩ => ⟨_, fun to => ?_, fun q hq => (has q hq).grow grows⟩
  refine Or.inr (Or.inr (Or.inl ⟨_, _, ?_, ?_, ?_, rfl⟩)) <;>
    simp [Bound, Term.getMapKeys_map, Term.mapLookup]

/-- A normal primary of the cluster takes its heartbeat (§5.1): COMMIT of its
view and commit-number is on the network for every other replica, and no
replica changes in the model. -/
theorem take_heartbeat (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} (live : LiveRel depth ids cs s)
    (np : (s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum) :
    ∃ r' E, Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) (.atom "heartbeat_tick") =
        .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ q, q ≠ p → s'.procs q = s.procs q) ∧
        ∀ q, q ≠ p → OnNet ids (afterStep cs p r' E).net q (.commit (s.procs p).viewNum (s.procs p).commitNum) := by
  have holds := live.rel.holds p
  have clean : Clean (.atom "heartbeat_tick") :=
    ⟨fun _ _ _ event => by have := event.struct; simp [Bound, Term.getMapKeys] at this,
      fun h => by simp [Bound, Term.getMapKeys] at h⟩
  obtain ⟨L, C, base⟩ := holds.base
  have post : Yields (Post (Asked (.atom "heartbeat_tick")) ids p (cs.reps p) s)
      (Elixir.Vsr.Replica.«route/2» (disp (depth + 2)) (.atom "heartbeat_tick") (cs.reps p)) := by
    rw [route_heartbeat]
    exact heartbeat_post (depth + 2) holds.named base holds.abs holds.mem holds.effects
  have did := heartbeat_did (depth + 2) holds.named base holds.abs np
  rw [← route_heartbeat] at did
  obtain ⟨r', E, stepped, s', live', steps, v, ⟨m, abs, has⟩, -, emitted⟩ :=
    take_did depth live .heartbeat clean (post.and_returns did)
  exact ⟨r', E, stepped, s', live', fun q hq => (steps.frame live.rel.reach).2 q hq,
    fun q hq => OnNet.of_effect (emitted _ (has q hq)) (abs _)⟩


/-- Emitting keeps every field but the effects. -/
theorem emit_keeps_map {E : List (Term × Term)} {L : List Term} (effects : Bound "effects" (.map E) (Term.list L))
    (x : Term) : Returns (Keeps emitKeys (.map E)) (Elixir.Vsr.Replica.«emit/2» (.map E) x) := by
  rw [emit_eq effects, Returns_ok]
  exact fun k hk y h => h.put fun eq => hk (eq ▸ by simp [emitKeys])

open Elixir.Vsr.Replica in
/-- Sending GET-STATE keeps every field but the effects. -/
theorem send_get_state_keeps {d : Dispatcher} {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {E : List (Term × Term)} {L : List Term} {w n : Nat} (named : Named d ids p (.map E))
    (view : Bound "view_number" (.map E) (.integer w)) (effects : Bound "effects" (.map E) (Term.list L)) :
    Returns (Keeps emitKeys (.map E)) («send_get_state/3» (.map E) (.integer n) (ids q)) := by
  unfold «send_get_state/3»
  simp only [named.self, named.exact, view, Except.pure_eq_ok, Except.ok_bind]
  by_cases same : q = p
  · subst same
    simp [boolTerm, Keeps.refl]
  · simp only [same, decide_false, boolTerm, Except.guard_ok]
    unfold «send_to/3»
    exact emit_keeps_map effects _

open Elixir.Vsr.Replica in
/-- A normal replica that takes a COMMIT of a later view `v` (§5.1, §7): it
moves to `v`, in view change. -/
theorem commit_later_did (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {v k : Nat} (event : CommitEvent e v k) (named : Named (disp (depth + 2)) ids p r)
    (abs : Abs r (s.procs p)) (mem : Mem ids p r s) (effects : Bound "effects" r .nil)
    (normal : (s.procs p).status = .normal) (later : (s.procs p).viewNum < v) :
    Returns (fun v' => Bound "view_number" v' (.integer v) ∧ Bound "status" v' (statusTerm .viewChange))
      («commit_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «commit_impl/2»
  simp only [event.struct, event.view, event.commit, normal_message_view_eq abs, Except.pure_eq_ok,
    Except.ok_bind]
  have effects0 : Bound "effects" (.map E) (Term.list []) := effects
  unfold nmv
  have old : ¬ v < (s.procs p).viewNum := by omega
  simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, named.primary_for_view,
    Except.ok_bind]
  unfold «start_state_transfer/3»
  refine Returns.bind (enter_view_eq named abs effects0 mem v).returns fun v₁ ⟨lnv, same, hlnv⟩ => ?_
  subst same hlnv
  have abs₁ := (enter_abs abs v).put (k := "effects")
    (Term.list [.atom "restart_primary_inactivity_timer"])
  have named₁ := (enter_named named (.integer v) (.integer ↑(entered (s.procs p) v).lastNormalView)).put
    (k := "effects") (Term.list [.atom "restart_primary_inactivity_timer"])
  have commit₁ : Bound "commit_number" (.map (Term.mapPut (.atom "effects")
      (Term.list [.atom "restart_primary_inactivity_timer"])
      (enterMap E (.integer v) (.integer ↑(entered (s.procs p) v).lastNormalView))))
      (.integer ↑(s.procs p).commitNum) := abs₁.commit
  simp only [commit₁, Except.pure_eq_ok, Except.ok_bind]
  refine (send_get_state_keeps named₁ abs₁.view Bound.put_same).mono fun v' keeps => ⟨keeps _ (by decide) _ ?_,
    keeps _ (by decide) _ ?_⟩
  · exact abs₁.view
  · have := abs₁.status
    simpa [entered, normal] using this


/-- A COMMIT of view `v`, `k` on the network for `p` is an event `p` takes, a
COMMIT of `v`, `k` in the model's network. -/
theorem OnNet.commit {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {v k : Nat} (rel : ClusterRel d ids cs s) (on : OnNet ids cs.net p (.commit v k)) :
    ∃ e, Delivered ids p cs.net e ∧ CommitEvent e v k ∧ .commit v k ∈ s.msgs := by
  obtain ⟨m, tag, mem, tagged, struct, abs⟩ := on
  obtain ⟨M, abs', sent⟩ := rel.net _ _ mem _ tagged struct
  simp only [MsgAbs, reduceCtorEq, and_false, exists_false, false_or, or_false, exists_const,
    Vrr.Msg.commit.injEq] at abs
  obtain ⟨v₀, k₀, struct₀, view₀, commit₀, rfl, rfl⟩ := abs
  refine ⟨m, .message mem tagged struct, ⟨struct₀, view₀, commit₀⟩, ?_⟩
  rcases abs' with ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨v', k', h, view', commit', rfl⟩ | ⟨_, _, h, -⟩ |
      ⟨_, _, _, _, _, _, h, -⟩ | ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩
  case inr.inr.inl =>
    have hv := bound_same view' view₀
    have hk := bound_same commit' commit₀
    simp only [Term.integer.injEq] at hv hk
    obtain rfl : v' = v := by omega
    obtain rfl : k' = k := by omega
    exact sent
  all_goals have := bound_same h struct₀; simp at this

/-- A normal replica takes a COMMIT of a later view `v` on the network (§5.1,
§7): it moves to `v`, in view change. -/
theorem take_commit_later (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {v k : Nat} (live : LiveRel depth ids cs s) (on : OnNet ids cs.net p (.commit v k))
    (normal : (s.procs p).status = .normal) (later : (s.procs p).viewNum < v) :
    ∃ e r' E, Clean e ∧ Delivered ids p cs.net e ∧
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        (s'.procs p).viewNum = v ∧ (s'.procs p).status = .viewChange := by
  have holds := live.rel.holds p
  obtain ⟨e, delivered, event, sent⟩ := on.commit live.rel
  obtain ⟨L, C, base⟩ := holds.base
  have post := (commit_post (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects sent
    (G := True) fun _ => live.good).yields trivial
  have did := commit_later_did depth event holds.named holds.abs holds.mem holds.effects normal later
  rw [← route_commit depth event] at post did
  have clean : Clean e := clean_of_struct event.struct (by decide) (by decide)
  obtain ⟨r', E, stepped, s', live', steps, w, ⟨view, status⟩, carry, -⟩ :=
    take_did depth live delivered clean (post.and_returns did)
  have holds' : Holds (disp (depth + 2)) ids p r' s' := by
    simpa [afterStep, Vrr.update] using live'.rel.holds p
  exact ⟨e, r', E, clean, delivered, stepped, s', live', (steps.frame live.rel.reach).2,
    holds_view holds' (carry _ (by decide) (by decide) _ view),
    holds_status holds' (carry _ (by decide) (by decide) _ status)⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
