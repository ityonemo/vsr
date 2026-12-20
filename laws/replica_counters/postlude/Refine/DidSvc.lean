module

public import Refine.DidView

@[expose] public section

/-! What START-VIEW-CHANGE did (§6.1, §6.2): a replica that receives one for a
later view moves to it and sends its own; one for its view, while in view
change, is counted; once `f` are counted, the replica has sent
DO-VIEW-CHANGE to the primary of the view. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

/-- Emitting an effect: the effects grow by it. -/
theorem emit_grows {E : List (Term × Term)} {L : List Term} (effects : Bound "effects" (.map E) (Term.list L))
    (x : Term) : Returns (fun v' => Grows (.map E) v' ∧ Has x v') (Elixir.Vsr.Replica.«emit/2» (.map E) x) := by
  rw [emit_eq effects, Returns_ok]
  exact ⟨grows_emit effects x, has_emit x⟩

/-- `v` has sent DO-VIEW-CHANGE for view `w` to the primary of `w`. -/
def SentDvc (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (w : Nat) (v : Term) : Prop :=
  ∃ m, (∃ (cmds : List Term) (lnv k : Nat), MsgAbs ids (ids (Vrr.primary c w)) m (.doViewChange w cmds lnv k p.val)) ∧
    Has (sendTerm (ids (Vrr.primary c w)) m) v

theorem SentDvc.grow {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {w : Nat} {v v' : Term}
    (sent : SentDvc ids p w v) (grows : Grows v v') : SentDvc ids p w v' := by
  obtain ⟨m, abs, has⟩ := sent
  exact ⟨m, abs, has.grow grows⟩

/-- What sending DO-VIEW-CHANGE when due did, from a replica that had sent it
already or not (`b`): `v'` has sent it if it had not before and now says it
has, and it says so once `f` START-VIEW-CHANGEs are counted. -/
def SendDid (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (w : Nat) (b : Bool) (v' : Term) : Prop :=
  ∃ b', Bound "do_view_change_sent" v' (boolTerm b') ∧ (b' = true → b = true ∨ SentDvc ids p w v') ∧
    ∃ Q : List (Vrr.Replica c), Bound "start_view_changes" v' (Term.list (Q.map ids)) ∧ (c.f ≤ Q.length → b' = true)

open Elixir.Vsr.Replica in
/-- Sending DO-VIEW-CHANGE when due (§6.2): what `maybe_send_dvc_post`
leaves, and the effects grow, and the replica has sent DO-VIEW-CHANGE once
`f` START-VIEW-CHANGEs are counted. -/
theorem maybe_send_dvc_did (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {v : Term} {L : List Term} {w : Nat} (live : Live A (disp (depth + 2)) ids p r₀ L w s v)
    {b : Bool} (dvc₀ : Bound "do_view_change_sent" v (boolTerm b)) :
    Yields (fun v' => Live A (disp (depth + 2)) ids p r₀ L w s v' ∧ Grows v v' ∧
      Keeps ["effects", "do_view_change_sent"] v v' ∧ SendDid ids p w b v')
      («maybe_send_do_view_change/1» (disp (depth + 2)) v) := by
  obtain ⟨s', post, kept, grow, view, vc, named, C, base⟩ := live
  have post' := post
  obtain ⟨steps, abs, mem, fixed, Lf, effects, ok⟩ := post'
  obtain ⟨Q, svcs, nodup, sent⟩ := mem.svcs
  obtain ⟨E, rfl⟩ := abs.map
  unfold «maybe_send_do_view_change/1»
  simp only [svcs, named.size, abs.dvc, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»]
  have hf : ((c.n : Int) - 1).tdiv 2 = c.f := by
    rw [Int.tdiv_eq_ediv_of_nonneg (by simp [Vrr.Config.n]; omega)]
    simp only [Vrr.Config.n]
    omega
  simp only [Erlang.erlang.«-/2_integers», Except.ok_bind, Erlang.erlang.«div/2_integers» _ _ (by decide : (2 : Int) ≠ 0),
    hf, List.length_map, Erlang.erlang.«>=/2_integers»]
  by_cases go : c.f ≤ Q.length ∧ (s'.procs p).dvcSent = false
  case neg =>
    have cond : Except.andAlso (Except.ok (if (c.f : Int) ≤ Q.length then Term.true else Term.false))
        (Erlang.erlang.«not/1» (boolTerm (s'.procs p).dvcSent)) = .ok (.atom "false") := by
      by_cases hq : (c.f : Int) ≤ Q.length
      · have : (s'.procs p).dvcSent = true := by
          cases h : (s'.procs p).dvcSent <;> simp_all; omega
        simp [hq, this, boolTerm, Erlang.erlang.«not/1», Term.true, Term.false]
      · simp [hq, Term.false]
    rw [cond]
    simp only [Except.ok_bind, Except.pure_eq_ok, Yields_ok]
    have hb : (s'.procs p).dvcSent = b := boolTerm_inj (bound_same abs.dvc dvc₀)
    refine ⟨⟨s', post, kept, grow, view, vc, named, C, base⟩, Grows.refl _, Keeps.refl _ _, b, dvc₀,
      fun h => Or.inl h, Q, svcs, fun h₂ => ?_⟩
    rw [← hb]
    cases hd : (s'.procs p).dvcSent
    · exact absurd ⟨by omega, hd⟩ go
    · rfl
  obtain ⟨enough, unsent⟩ := go
  subst view
  have cond : Except.andAlso (Except.ok (if (c.f : Int) ≤ Q.length then Term.true else Term.false))
      (Erlang.erlang.«not/1» (boolTerm (s'.procs p).dvcSent)) = .ok (.atom "true") := by
    have hq : (c.f : Int) ≤ Q.length := by omega
    simp [hq, unsent, boolTerm, Erlang.erlang.«not/1», Term.true, Term.false]
  rw [cond]
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have hlen := logAbs.length
  simp only [abs.view, named.primary_for_view, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1»,
    Except.guard_ok, Term.true]
  rw [update_bound abs.dvc, Except.ok_bind]
  let ps := s'.procs p
  let s₁ : Vrr.Sys c Term := ⟨Vrr.update s'.procs p { ps with dvcSent := true },
    s'.msgs ++ [.doViewChange ps.viewNum ps.log ps.lastNormalView ps.commitNum p.val]⟩
  have card := svc_card nodup sent
  have step : Vrr.Step p s' s₁ :=
    Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl
      ⟨vc, unsent, by omega, rfl, rfl⟩
  have same : s₁.procs p = { ps with dvcSent := true } := by simp [s₁, Vrr.update]
  have abs₁ : Abs (.map (Term.mapPut (.atom "do_view_change_sent") (.atom "true") E)) (s₁.procs p) := by
    rw [same]
    exact ⟨abs.view.put (by decide), abs.status.put (by decide), abs.live, ⟨L, log'.put (by decide), logAbs⟩,
      abs.commit.put (by decide), abs.lnv.put (by decide), Bound.put_same, abs.op.put (by decide), abs.table_put _, abs.exec.put⟩
  have post₁ : PostAt A ids p r₀ s s₁ (.map (Term.mapPut (.atom "do_view_change_sent") (.atom "true") E)) :=
    ⟨steps.snoc step (Vrr.CmdsKept.of_msgs step (by intro _ _ _ _ h; simp [s₁] at h)).from, abs₁, (mem.put _).mono (by rw [same]) fun _ h => List.mem_append_left _ h,
      fixed.put _, Lf, effects.put (by decide),
      ok.mono (fun _ h => List.mem_append_left _ h) (by rw [same]; exact List.prefix_refl _)⟩
  simp only [log', abs.lnv, abs.view, base.op, abs.commit, named.self, Except.pure_eq_ok, Except.ok_bind]
  have base₁ : Base (.map (Term.mapPut (.atom "do_view_change_sent") (.atom "true") E)) L L.length C := base.put
  have named₁ := named.put (k := "do_view_change_sent") (.atom "true")
  unfold «send_to/3»
  have effects₁ : Bound "effects" (.map (Term.mapPut (.atom "do_view_change_sent") (.atom "true") E))
      (Term.list Lf) := effects.put (by decide)
  refine (((emit_send (M := .doViewChange ps.viewNum ps.log ps.lastNormalView ps.commitNum p.val) post₁ ?msg
    (by simp [s₁])).and_returns (emit_keeps base₁ _)).and_returns (emit_grows effects₁ _)).mono
      fun v'' ⟨⟨h, base'', keeps''⟩, grows'', has''⟩ =>
      ⟨⟨s₁, h, kept.trans (Vrr.CmdsKept.step step (by rw [same])), fun _ m => List.mem_append_left _ (grow _ m),
        by rw [same], by rw [same]; exact vc,
        named₁.keep keeps'' (by decide) (by decide) (by decide),
        C, base''⟩, (Grows.put (by decide)).trans grows'',
        fun k hk x hx => keeps'' k (fun e => hk (by simp [emitKeys] at e; simp [e])) x
          (hx.put fun e => hk (by simp [← e])),
        true, keeps'' _ (by decide) _ Bound.put_same, fun _ => Or.inr ⟨_, ⟨ps.log, ps.lastNormalView, ps.commitNum, ?msg⟩, has''⟩,
        Q, keeps'' _ (by decide) _ (svcs.put (by decide)), fun _ => rfl⟩
  refine Or.inr (Or.inr (Or.inr (Or.inr (Or.inl ⟨ps.viewNum, L, ps.log, ps.lastNormalView, ps.commitNum, p,
    ?_, ?_, ?_, logAbs, ?_, ?_, ?_, ?_, rfl⟩)))) <;> simp [Bound, Term.getMapKeys_map, Term.mapLookup, hlen, ps]

/-- The START-VIEW-CHANGEs `v'` counts: those `v` counted, and `q`'s, unless
it is the replica's own. -/
def Counts (ids : Vrr.Replica c → Term) (p q : Vrr.Replica c) (v v' : Term) : Prop :=
  ∀ Q₀ : List (Vrr.Replica c), Bound "start_view_changes" v (Term.list (Q₀.map ids)) →
    ∃ Q' : List (Vrr.Replica c), Bound "start_view_changes" v' (Term.list (Q'.map ids)) ∧ (∀ x ∈ Q₀, x ∈ Q') ∧ (q ≠ p → q ∈ Q')

open Elixir.Vsr.Replica in
/-- Counting a START-VIEW-CHANGE (§6.2): what `count_svc_post` leaves, and
the effects grow, `q` is counted, and DO-VIEW-CHANGE has been sent once `f`
are. -/
theorem count_svc_did (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {s : Vrr.Sys c Term} {v : Term} {L : List Term} {w : Nat} (live : Live A (disp (depth + 2)) ids p r₀ L w s v)
    (sent : .startViewChange w q.val ∈ s.msgs) {b : Bool} (dvc₀ : Bound "do_view_change_sent" v (boolTerm b)) :
    Yields (fun v' => Live A (disp (depth + 2)) ids p r₀ L w s v' ∧ Grows v v' ∧ SendDid ids p w b v' ∧
      Counts ids p q v v') («count_start_view_change/2» (disp (depth + 2)) v (ids q)) := by
  obtain ⟨s', post, kept, grow, view, vc, named, C, base⟩ := live
  have m : .startViewChange (s'.procs p).viewNum q.val ∈ s'.msgs := view ▸ grow _ sent
  obtain ⟨E, rfl⟩ := post.2.1.map
  obtain ⟨Q, svcs, nodup, others⟩ := post.2.2.1.svcs
  unfold «count_start_view_change/2»
  simp only [named.self, svcs, named.distinct, Except.pure_eq_ok, Except.ok_bind, Elixir.Enum.«member?/2»,
    Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true, member_ids named]
  -- The senders remembered after counting `q`.
  let Q' := if q = p ∨ q ∈ Q then Q else q :: Q
  have list : (if q = p ∨ q ∈ Q then Term.list (Q.map ids) else Term.cons (ids q) (Term.list (Q.map ids))) =
      Term.list (Q'.map ids) := by
    simp only [Q']; split <;> simp [Term.list]
  have nodup' : Q'.Nodup := by
    simp only [Q']; split
    · exact nodup
    · rename_i h; simp only [not_or] at h; exact List.nodup_cons.mpr ⟨h.2, nodup⟩
  have sent' : ∀ x ∈ Q', x ≠ p ∧ .startViewChange (s'.procs p).viewNum x.val ∈ s'.msgs := by
    simp only [Q']; split
    · exact others
    · rename_i h; simp only [not_or] at h
      intro x hx
      rcases List.mem_cons.mp hx with rfl | hx
      · exact ⟨h.1, m⟩
      · exact others x hx
  have h9 : Except.orElse (.ok (boolTerm (decide (q = p)))) (.ok (boolTerm (decide (q ∈ Q)))) =
      .ok (boolTerm (decide (q = p ∨ q ∈ Q))) := by
    by_cases h1 : q = p <;> by_cases h2 : q ∈ Q <;> simp [h1, h2, boolTerm, Except.orElse, Term.true, Term.false]
  rw [h9, Except.ok_bind]
  have put : ∀ X : Term, X = Term.list (Q'.map ids) →
      Yields (fun v' => Live A (disp (depth + 2)) ids p r₀ L w s v' ∧ Grows (.map E) v' ∧ SendDid ids p w b v' ∧
        Counts ids p q (.map E) v') (do
        let _22 ← Except.guard (Erlang.erlang.«is_map/1» (Term.map E))
          (fun _ => Erlang.maps.«update/3» (Term.atom "start_view_changes") X (Term.map E))
          fun _ => Except.error (Exception.error (Term.tuple #[Term.atom "badmap", Term.map E]))
        «maybe_send_do_view_change/1» (disp (depth + 2)) _22) := by
    rintro X rfl
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    obtain ⟨S, votes⟩ := base.votes
    rw [update_bound votes, Except.ok_bind]
    refine (maybe_send_dvc_did depth ⟨s', post.put_svcs nodup' sent', kept, grow, view, vc, named.put _, _,
      base.put_votes _⟩ (dvc₀.put (by decide))).mono fun v' ⟨live', grows', keeps', did'⟩ =>
        ⟨live', (Grows.put (by decide)).trans grows', did', fun Q₀ h₀ => ⟨Q', keeps' _ (by decide) _ Bound.put_same,
          fun x hx => ?_, fun hq => ?_⟩⟩
    · have same := list_inj (bound_same h₀ svcs)
      have : ids x ∈ Q.map ids := same ▸ List.mem_map_of_mem hx
      obtain ⟨y, hy, eq⟩ := List.mem_map.mp this
      obtain rfl := named.inj eq
      simp only [Q']; split
      · exact hy
      · exact List.mem_cons_of_mem _ hy
    · simp only [Q']; split
      · rename_i h; exact h.resolve_left hq
      · exact List.mem_cons_self
  by_cases hq : q = p ∨ q ∈ Q
  · have := decide_eq_true hq
    simp only [this, boolTerm]
    exact put _ (by simp [Q', hq])
  · have := decide_eq_false hq
    simp only [this, boolTerm]
    exact put _ (by simp [Q', hq, Term.list])


theorem Live.bounds {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {L : List Term} {w : Nat}
    {s : Vrr.Sys c Term} {v : Term} (live : Live A d ids p r₀ L w s v) :
    Bound "view_number" v (.integer w) ∧ Bound "status" v (statusTerm .viewChange) := by
  obtain ⟨s', post, -, -, view, vc, -⟩ := live
  exact ⟨view ▸ post.2.1.view, vc ▸ post.2.1.status⟩

theorem Live.counted {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {L : List Term} {w : Nat}
    {s : Vrr.Sys c Term} {v : Term} (live : Live A d ids p r₀ L w s v) :
    ∃ Q : List (Vrr.Replica c), Bound "start_view_changes" v (Term.list (Q.map ids)) := by
  obtain ⟨s', post, -⟩ := live
  obtain ⟨Q, h, -⟩ := post.2.2.1.svcs
  exact ⟨Q, h⟩

/-- What a START-VIEW-CHANGE did: the replica is in view `w`, in view change,
and has counted `q`, unless `q` is itself. -/
def SvcDid (ids : Vrr.Replica c → Term) (p q : Vrr.Replica c) (w : Nat) (v : Term) : Prop :=
  Bound "view_number" v (.integer w) ∧ Bound "status" v (statusTerm .viewChange) ∧
    ∃ Q : List (Vrr.Replica c), Bound "start_view_changes" v (Term.list (Q.map ids)) ∧ (q ≠ p → q ∈ Q)

open Elixir.Vsr.Replica in
/-- START-VIEW-CHANGE for a later view `w` from `q` (§6.1, §6.2): the replica
moves to `w`, sends START-VIEW-CHANGE to every other replica, counts `q`, and
has sent DO-VIEW-CHANGE once `f` are counted. -/
theorem svc_later_did (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {w : Nat} {L : List Term} {C : Term} (event : SvcEvent ids e w q)
    (named : Named (disp (depth + 2)) ids p r) (base : Base r L L.length C) (abs : Abs r (s.procs p))
    (mem : Mem ids p r s) (effects : Bound "effects" r .nil) (sent : .startViewChange w q.val ∈ s.msgs)
    (later : (s.procs p).viewNum < w) (one : 1 ≤ c.f) :
    Yields (fun v => Post A ids p r s v ∧ SvcDid ids p q w v ∧ SendDid ids p w false v ∧
      ∃ m, (∀ to, MsgAbs ids to m (.startViewChange w p.val)) ∧ ∀ x, x ≠ p → Has (sendTerm (ids x) m) v)
      («start_view_change_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «start_view_change_impl/2»
  simp only [event.struct, event.view, event.replica, abs.view, abs.status, Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«>/2_integers», Erlang.erlang.«==/2_integers»]
  have : ((s.procs p).viewNum : Int) < w := by omega
  simp only [this, ↓reduceIte, Term.true]
  refine Yields.bind ((start_view_change_post (A := A) depth named base abs mem effects later fun s₁ h =>
    Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl ⟨w, Or.inl ⟨q.val, sent⟩, h⟩).and_returns
    (start_view_change_did depth named base abs mem effects one)) fun v ⟨live, _, _, dvc, _, m, mabs, has⟩ => ?_
  obtain ⟨Q₀, h₀⟩ := live.counted
  refine (count_svc_did depth live sent dvc).mono fun v' ⟨live', grows, did, counts⟩ => ?_
  obtain ⟨Q', h', -, hq⟩ := counts Q₀ h₀
  exact ⟨live'.post, ⟨live'.bounds.1, live'.bounds.2, Q', h', hq⟩, did, m, mabs, fun x hx => (has x hx).grow grows⟩

open Elixir.Vsr.Replica in
/-- START-VIEW-CHANGE for its view `w` from `q`, at a replica in view change
(§6.2): it counts `q`, keeps what it counted, and has sent DO-VIEW-CHANGE once
`f` are counted. -/
theorem svc_current_did (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {L : List Term} {C : Term} (event : SvcEvent ids e (s.procs p).viewNum q)
    (named : Named (disp (depth + 2)) ids p r) (base : Base r L L.length C) (abs : Abs r (s.procs p))
    (mem : Mem ids p r s) (effects : Bound "effects" r .nil)
    (sent : .startViewChange (s.procs p).viewNum q.val ∈ s.msgs) (vc : (s.procs p).status = .viewChange) :
    Yields (fun v => Post A ids p r s v ∧ SvcDid ids p q (s.procs p).viewNum v ∧
      SendDid ids p (s.procs p).viewNum (s.procs p).dvcSent v ∧ Counts ids p q r v)
      («start_view_change_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «start_view_change_impl/2»
  simp only [event.struct, event.view, event.replica, abs.view, abs.status, Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«>/2_integers», Erlang.erlang.«==/2_integers»]
  have : ¬ ((s.procs p).viewNum : Int) < (s.procs p).viewNum := by omega
  simp only [this, ↓reduceIte, Term.false]
  simp only [vc, statusTerm_viewChange, status_eq, ↓reduceIte, Term.true, Except.andAlso_true]
  have live : Live A (disp (depth + 2)) ids p (.map E) L (s.procs p).viewNum s (.map E) :=
    ⟨s, PostAt.start abs mem effects, Vrr.CmdsKept.refl s, fun _ h => h, rfl, vc, named, C, base⟩
  refine (count_svc_did depth live sent abs.dvc).mono fun v' ⟨live', _, did, counts⟩ => ?_
  obtain ⟨Q₀, h₀⟩ := live.counted
  obtain ⟨Q', h', -, hq⟩ := counts Q₀ h₀
  exact ⟨live'.post, ⟨live'.bounds.1, live'.bounds.2, Q', h', hq⟩, did, counts⟩


/-- A START-VIEW-CHANGE on the network for `p` is an event `p` takes, and is
in the model's network. -/
theorem OnNet.svc {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p q : Vrr.Replica c} {w : Nat} (rel : ClusterRel d ids cs s) (on : OnNet ids cs.net p (.startViewChange w q.val)) :
    ∃ m, Delivered ids p cs.net m ∧ SvcEvent ids m w q ∧ .startViewChange w q.val ∈ s.msgs := by
  obtain ⟨m, tag, mem, tagged, struct, abs⟩ := on
  obtain ⟨M, abs', sent⟩ := rel.net _ _ mem _ tagged struct
  have event : SvcEvent ids m w q := by
    simp only [MsgAbs, reduceCtorEq, and_false, exists_false, false_or, or_false, exists_const,
      Vrr.Msg.startViewChange.injEq] at abs
    obtain ⟨w', q', h, view, rep, rfl, hq⟩ := abs
    obtain rfl : q' = q := Fin.ext hq.symm
    exact ⟨h, view, rep⟩
  refine ⟨m, .message mem tagged struct, event, ?_⟩
  rcases abs' with ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, h, -⟩ | ⟨w', q', h, view, rep, rfl⟩ |
      ⟨_, _, _, _, _, _, h, -⟩ | ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩
  case inr.inr.inr.inl =>
    have hw := bound_same view event.view
    simp only [Term.integer.injEq] at hw
    obtain rfl : w' = w := by omega
    obtain rfl := (rel.holds p).named.inj (bound_same rep event.replica)
    exact sent
  all_goals have := bound_same h event.struct; simp at this


/-- An event that is a struct other than REQUEST and the request-number
exchange is clean. -/
theorem clean_of_struct {e : Term} {tag : String} (struct : Bound "__struct__" e (.atom tag))
    (notRequest : tag ≠ "Elixir.Vsr.Message.Request")
    (notGrn : tag ≠ "Elixir.Vsr.Message.GetRequestNumber") : Clean e :=
  ⟨fun _ _ _ event => by
      have := bound_same struct event.struct
      simp only [Term.atom.injEq] at this
      exact absurd this notRequest,
    fun h => by
      have := bound_same struct h
      simp only [Term.atom.injEq] at this
      exact absurd this notGrn⟩

/-- `p` has sent DO-VIEW-CHANGE for view `w`: it is on the network for the
primary of `w`. -/
def DvcOnNet (ids : Vrr.Replica c → Term) (net : List (Term × Term)) (p : Vrr.Replica c) (w : Nat) : Prop :=
  ∃ (cmds : List Term) (lnv k : Nat), OnNet ids net (Vrr.primary c w) (.doViewChange w cmds lnv k p.val)

theorem DvcOnNet.mono {ids : Vrr.Replica c → Term} {net net' : List (Term × Term)} {p : Vrr.Replica c} {w : Nat}
    (on : DvcOnNet ids net p w) (grow : ∀ x ∈ net, x ∈ net') : DvcOnNet ids net' p w := by
  obtain ⟨cmds, lnv, k, on⟩ := on
  exact ⟨cmds, lnv, k, on.mono grow⟩

/-- The replica `r` of `p` says whether it sent DO-VIEW-CHANGE for `w`; if
it says so, it had before (`b`) or it is on the network; and it says so once it
has counted `f` START-VIEW-CHANGEs. -/
def DvcOk (ids : Vrr.Replica c → Term) (net : List (Term × Term)) (p : Vrr.Replica c) (w : Nat) (b : Prop)
    (r : Term) : Prop :=
  ∃ b', Bound "do_view_change_sent" r (boolTerm b') ∧ (b' = true → b ∨ DvcOnNet ids net p w) ∧
    ∃ Q : List (Vrr.Replica c), Bound "start_view_changes" r (Term.list (Q.map ids)) ∧ (c.f ≤ Q.length → b' = true)

theorem SendDid.after {ids : Vrr.Replica c → Term} {cs : Cluster c} {p : Vrr.Replica c} {w : Nat} {b : Bool}
    {v r' : Term} {E : List Term} (did : SendDid ids p w b v) (carry : Carry v r') (emitted : ∀ x, Has x v → x ∈ E) :
    DvcOk ids (afterStep cs p r' E).net p w (b = true) r' := by
  obtain ⟨b', dvc, sent, Q, svcs, due⟩ := did
  exact ⟨b', carry _ (by decide) (by decide) _ dvc, fun h => (sent h).imp id fun ⟨m, ⟨cmds, lnv, k, abs⟩, has⟩ =>
    ⟨cmds, lnv, k, OnNet.of_effect (emitted _ has) abs⟩, Q, carry _ (by decide) (by decide) _ svcs, due⟩

theorem SvcDid.carry {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {w : Nat} {v r' : Term}
    (did : SvcDid ids p q w v) (carry : Carry v r') : SvcDid ids p q w r' := by
  obtain ⟨view, status, Q, svcs, hq⟩ := did
  exact ⟨carry _ (by decide) (by decide) _ view, carry _ (by decide) (by decide) _ status, Q,
    carry _ (by decide) (by decide) _ svcs, hq⟩


/-- A replica takes a START-VIEW-CHANGE on the network for a later view `w`
(§6.1): it moves to `w`, in view change, counting the sender; its own
START-VIEW-CHANGE is on the network for every other replica; and once it has
counted `f`, its DO-VIEW-CHANGE is on the network for the primary of `w`. -/
theorem take_svc_later (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p q : Vrr.Replica c} {w : Nat} (live : LiveRel depth ids cs s)
    (on : OnNet ids cs.net p (.startViewChange w q.val)) (later : (s.procs p).viewNum < w) (one : 1 ≤ c.f) :
    ∃ e r' E, Clean e ∧ Delivered ids p cs.net e ∧
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        SvcDid ids p q w r' ∧ DvcOk ids (afterStep cs p r' E).net p w False r' ∧
        ∀ x, x ≠ p → OnNet ids (afterStep cs p r' E).net x (.startViewChange w p.val) := by
  have holds := live.rel.holds p
  obtain ⟨e, delivered, event, sent⟩ := on.svc live.rel
  obtain ⟨L, C, base⟩ := holds.base
  have route := svc_later_did (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects sent
    later one
  rw [← route_svc depth event] at route
  have clean : Clean e := clean_of_struct event.struct (by decide) (by decide)
  obtain ⟨r', E, stepped, s', live', steps, v, ⟨did, dvc, m, abs, has⟩, carry, emitted⟩ :=
    take_did depth live delivered clean
      (route.mono fun _ h => ⟨h.1, h.2⟩)
  refine ⟨e, r', E, clean, delivered, stepped, s', live', (steps.frame live.rel.reach).2, did.carry carry, ?_,
    fun x hx => OnNet.of_effect (emitted _ (has x hx)) (abs _)⟩
  have := dvc.after (cs := cs) carry emitted
  obtain ⟨b', h₁, h₂, h₃⟩ := this
  exact ⟨b', h₁, fun h => .inr ((h₂ h).resolve_left (by simp)), h₃⟩

/-- A replica in view change takes a START-VIEW-CHANGE of its view on the
network (§6.2): it counts the sender, keeping what it counted, and once it has
counted `f`, its DO-VIEW-CHANGE is on the network for the primary of the view,
unless it had sent it before. -/
theorem take_svc_current (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p q : Vrr.Replica c} (live : LiveRel depth ids cs s)
    (on : OnNet ids cs.net p (.startViewChange (s.procs p).viewNum q.val)) (vc : (s.procs p).status = .viewChange) :
    ∃ e r' E, Clean e ∧ Delivered ids p cs.net e ∧
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        SvcDid ids p q (s.procs p).viewNum r' ∧
        DvcOk ids (afterStep cs p r' E).net p (s.procs p).viewNum ((s.procs p).dvcSent = true) r' ∧
        ∀ Q₀ : List (Vrr.Replica c), Bound "start_view_changes" (cs.reps p) (Term.list (Q₀.map ids)) →
          ∃ Q' : List (Vrr.Replica c), Bound "start_view_changes" r' (Term.list (Q'.map ids)) ∧
            (∀ x ∈ Q₀, x ∈ Q') ∧ (q ≠ p → q ∈ Q') := by
  have holds := live.rel.holds p
  obtain ⟨e, delivered, event, sent⟩ := on.svc live.rel
  obtain ⟨L, C, base⟩ := holds.base
  have route := svc_current_did (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects sent vc
  rw [← route_svc depth event] at route
  have clean : Clean e := clean_of_struct event.struct (by decide) (by decide)
  obtain ⟨r', E, stepped, s', live', steps, v, ⟨did, dvc, counts⟩, carry, emitted⟩ :=
    take_did depth live delivered clean
      (route.mono fun _ h => ⟨h.1, h.2⟩)
  refine ⟨e, r', E, clean, delivered, stepped, s', live', (steps.frame live.rel.reach).2, did.carry carry,
    dvc.after carry emitted, fun Q₀ h₀ => ?_⟩
  obtain ⟨Q', h', sub, hq⟩ := counts Q₀ h₀
  exact ⟨Q', carry _ (by decide) (by decide) _ h', sub, hq⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
