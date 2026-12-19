module

public import Refine.Timers
public import Refine.NewState
public import Counters.Pin

@[expose] public section

/-! Starting a view change (§6.1) and sending DO-VIEW-CHANGE (§6.2). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {r₀ : Term}

theorem Steps.snoc {p : Vrr.Replica c} {s s' s'' : Vrr.Sys c Term} :
    Steps p s s' → Vrr.Step p s' s'' → Steps p s s''
  | .refl, last => .step last .refl
  | .step first rest, last => .step first (Steps.snoc rest last)

theorem Keeps.trans {ks : List String} {u v w : Term} (a : Keeps ks u v) (b : Keeps ks v w) : Keeps ks u w :=
  fun k hk x h => b k hk x (a k hk x h)

theorem Keeps.mono {ks ks' : List String} {v v' : Term} (keeps : Keeps ks v v') (sub : ∀ k ∈ ks, k ∈ ks') :
    Keeps ks' v v' := fun k hk x h => keeps k (fun mem => hk (sub k mem)) x h

/-- Keys an emission leaves. -/
def emitKeys : List String := ["effects", "log_write"]

theorem emit_keeps {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) (x : Term) :
    Returns (fun v' => Base v' L O C ∧ Keeps emitKeys v v') (Elixir.Vsr.Replica.«emit/2» v x) := by
  obtain ⟨E, rfl⟩ := base.map
  obtain ⟨Ef, effects⟩ := base.effects
  rw [emit_eq effects, Returns_ok]
  exact ⟨base.put_effects _, fun k hk y h => h.put fun eq => hk (eq ▸ by simp [emitKeys])⟩

open Elixir.Vsr.Replica in
theorem emit_persist_keeps {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) :
    Returns (fun v' => Base v' L O C ∧ Keeps emitKeys v v') («emit_persist/1» v) := by
  obtain ⟨E, rfl⟩ := base.map
  unfold «emit_persist/1»
  dsimp only
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (Q := fun v' => Base v' L O C ∧ Keeps emitKeys (.map E) v') ?_ fun v' ⟨base', keeps⟩ => ?_
  · rcases update_cases (.atom "log_write") (.atom "nil") E with updated | ⟨e, raised, ne⟩
    · rw [updated, Returns_ok]
      exact ⟨base.put, fun k hk y h => h.put fun eq => hk (eq ▸ by simp [emitKeys])⟩
    · rw [raised, Returns_error]; exact ne
  refine Returns.bind (durable_total _) fun _ _ => ?_
  read_any
  exact (emit_keeps base' _).mono fun _ ⟨b, k⟩ => ⟨b, Keeps.trans keeps k⟩

open Elixir.Vsr.Replica in
theorem broadcast_keeps (depth : Nat) {v m : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) :
    Returns (fun v' => Base v' L O C ∧ Keeps emitKeys v v') («broadcast/2» (disp depth) v m) := by
  obtain ⟨R, Ms, replicas, set⟩ := base.replicas
  obtain ⟨keys, keys_eq⟩ := mapset_to_list (disp depth) set
  unfold «broadcast/2»
  simp only [replicas, Except.pure_eq_ok, Except.ok_bind, keys_eq]
  refine Returns.bind (emit_persist_keeps base) fun v' holds => ?_
  refine reduce_list _ (fun a => Base a L O C ∧ Keeps emitKeys v a) _ (fun x a holds => ?_) keys v' holds
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-broadcast/2-fun-0-/2».pure]
  unfold «-broadcast/2-fun-0-/3»
  exact (emit_keeps holds.1 _).mono fun _ ⟨b, k⟩ => ⟨b, Keeps.trans holds.2 k⟩

/-- `f` START-VIEW-CHANGEs remembered make the model's count. -/
theorem svc_card {p : Vrr.Replica c} {Q : List (Vrr.Replica c)}
    {s : Vrr.Sys c Term} (nodup : Q.Nodup) (sent : ∀ q ∈ Q, q ≠ p ∧ .startViewChange (s.procs p).viewNum q.val ∈ s.msgs) :
    Q.length ≤ Vrr.card (s.msgs.filterMap (Vrr.svcFrom (s.procs p).viewNum p.val)) := by
  have := Vrr.length_le_of_nodup_subset (l := Q.map Fin.val)
    (m := (s.msgs.filterMap (Vrr.svcFrom (s.procs p).viewNum p.val)).eraseDups)
    (Vrr.nodup_map_of_inj nodup fun a _ b _ h => Fin.ext h) (Vrr.nodup_eraseDups _) fun x hx => by
      obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hx
      obtain ⟨ne, m⟩ := sent q hq
      refine List.mem_eraseDups.mpr (List.mem_filterMap.mpr ⟨_, m, ?_⟩)
      have ne' : ¬ (q : Nat) = p := fun h => ne (Fin.ext h)
      simp [Vrr.svcFrom, ne']
  simpa [Vrr.card] using this

/-- What a handler leaves in view change: `PostAt` a system where `p` is in
view change, with the names and counters of the code kept. -/
def Live (d : Dispatcher) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r₀ : Term) (L : List Term) (w : Nat)
    (s : Vrr.Sys c Term) (v : Term) : Prop :=
  ∃ s', PostAt ids p r₀ s s' v ∧ (∀ M ∈ s.msgs, M ∈ s'.msgs) ∧ (s'.procs p).viewNum = w ∧
    (s'.procs p).status = .viewChange ∧ Named d ids p v ∧ ∃ C, Base v L L.length C

theorem Live.post {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {L : List Term} {w : Nat}
    {s : Vrr.Sys c Term} {v : Term} (live : Live d ids p r₀ L w s v) : Post ids p r₀ s v := by
  obtain ⟨s', post, -⟩ := live
  exact post.post

open Elixir.Vsr.Replica in
/-- In view change, with START-VIEW-CHANGEs from `f` others and none sent
yet, send DO-VIEW-CHANGE to the primary of the view (§6.2). -/
theorem maybe_send_dvc_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {v : Term} {L : List Term} {w : Nat} (live : Live (disp (depth + 2)) ids p r₀ L w s v) :
    Returns (Live (disp (depth + 2)) ids p r₀ L w s) («maybe_send_do_view_change/1» (disp (depth + 2)) v) := by
  obtain ⟨s', post, grow, view, vc, named, C, base⟩ := live
  have post' := post
  obtain ⟨steps, abs, mem, fixed, Lf, effects, ok⟩ := post'
  obtain ⟨Q, svcs, nodup, sent⟩ := mem.svcs
  obtain ⟨E, rfl⟩ := abs.map
  unfold «maybe_send_do_view_change/1»
  simp only [svcs, named.size, abs.dvc vc, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»]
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
    simp only [Except.ok_bind, Except.pure_eq_ok, Returns_ok]
    exact ⟨s', post, grow, view, vc, named, C, base⟩
  obtain ⟨enough, unsent⟩ := go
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
  rcases update_cases (.atom "do_view_change_sent") (.atom "true") E with updated | ⟨e, raised, ne⟩
  case inr =>
    simp only [raised, Except.error_bind, Returns_error]; exact ne
  rw [updated, Except.ok_bind]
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
      abs.commit.put (by decide), fun h => (abs.lnv h).put (by decide), fun _ => Bound.put_same, abs.op.put (by decide), abs.table_put _⟩
  have post₁ : PostAt ids p r₀ s s₁ (.map (Term.mapPut (.atom "do_view_change_sent") (.atom "true") E)) :=
    ⟨steps.snoc step, abs₁, (mem.put _).mono (by rw [same]) fun _ h => List.mem_append_left _ h,
      fixed.put _, Lf, effects.put (by decide), ok.mono fun _ h => List.mem_append_left _ h⟩
  simp only [log', abs.lnv vc, abs.view, base.op, abs.commit, named.self, Except.pure_eq_ok, Except.ok_bind]
  have base₁ : Base (.map (Term.mapPut (.atom "do_view_change_sent") (.atom "true") E)) L L.length C := base.put
  have named₁ := named.put (k := "do_view_change_sent") (.atom "true")
  unfold «send_to/3»
  refine Returns.bind ((emit_persist_post post₁).and (emit_persist_keeps base₁)) fun v' ⟨post', base', keeps'⟩ => ?_
  refine ((emit_send (M := .doViewChange ps.viewNum ps.log ps.lastNormalView ps.commitNum p.val) post' ?_
    (by simp [s₁])).and (emit_keeps base' _)).mono fun v'' ⟨h, base'', keeps''⟩ =>
      ⟨s₁, h, fun _ m => List.mem_append_left _ (grow _ m), by rw [same]; exact view, by rw [same]; exact vc,
        named₁.keep (Keeps.trans keeps' keeps'') (by decide) (by decide) (by decide),
        C, base''⟩
  refine Or.inr (Or.inr (Or.inr (Or.inr (Or.inl ⟨ps.viewNum, L, ps.log, ps.lastNormalView, ps.commitNum, p,
    ?_, ?_, ?_, logAbs, ?_, ?_, ?_, ?_, rfl⟩)))) <;> simp [Bound, Term.getMapKeys_map, Term.mapLookup, hlen, ps]

open Elixir.Vsr.Replica in
/-- Moving to a later view `w` and sending START-VIEW-CHANGE (§6.1) is the
model's `startViewChange`, which `wrap` makes a step. -/
theorem start_view_change_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {E : List (Term × Term)} {L : List Term} {C : Term} {w : Nat}
    (named : Named (disp (depth + 2)) ids p (.map E)) (base : Base (.map E) L L.length C)
    (abs : Abs (.map E) (s.procs p)) (effects : Bound "effects" (.map E) .nil)
    (later : (s.procs p).viewNum < w)
    (wrap : ∀ s₁, Vrr.startViewChange p s s₁ w → Vrr.Step p s s₁) :
    Returns (Live (disp (depth + 2)) ids p (.map E) L w s) («start_view_change/2» (disp (depth + 2)) (.map E) (.integer w)) := by
  have effects0 : Bound "effects" (.map E) (Term.list []) := effects
  unfold «start_view_change/2»
  refine Returns.bind (enter_view_eq named abs effects0 w) fun v₁ ⟨lnv, same, hlnv⟩ => ?_
  subst same hlnv
  have abs₁ := (enter_abs abs w).put (k := "effects") (Term.list [.atom "restart_primary_inactivity_timer"])
  have named₁ := (enter_named named (.integer w) (.integer ↑(entered (s.procs p) w).lastNormalView)).put
    (k := "effects") (Term.list [.atom "restart_primary_inactivity_timer"])
  have base₁ := (enter_base base (.integer w) (.integer ↑(entered (s.procs p) w).lastNormalView)).put_effects
    [.atom "restart_primary_inactivity_timer"]
  have mem₁ : Mem ids p (.map (Term.mapPut (.atom "effects") (Term.list [.atom "restart_primary_inactivity_timer"])
      (enterMap E (.integer w) (.integer ↑(entered (s.procs p) w).lastNormalView)))) s :=
    (Mem.empty _ (by simp only [enterMap]; puts) (by simp only [enterMap]; puts)
      (by simp only [enterMap]; puts)).put _
  simp only [named₁.self, Except.pure_eq_ok, Except.ok_bind]
  let s₁ : Vrr.Sys c Term := ⟨Vrr.update s.procs p (entered (s.procs p) w), s.msgs ++ [.startViewChange w p.val]⟩
  have step : Vrr.Step p s s₁ := wrap s₁ ⟨abs.live, later, rfl, rfl⟩
  have same : s₁.procs p = entered (s.procs p) w := by simp [s₁, Vrr.update]
  have post₁ : PostAt ids p (.map E) s s₁ _ :=
    ⟨.step step .refl, by rw [same]; exact abs₁, (Mem.empty _ (by simp only [enterMap]; puts)
      (by simp only [enterMap]; puts) (by simp only [enterMap]; puts)).put _,
      (enter_fixed (Fixed.refl _) _ _).put _, _, Bound.put_same,
      (SendsOk.nil _ _).other fun to m h => by simp at h⟩
  refine Returns.bind ((broadcast_post (depth + 2) post₁ base₁ (M := .startViewChange w p.val) (fun to => ?_)
      (by simp [s₁])).and (broadcast_keeps (depth + 2) base₁)) fun v₂ ⟨post₂, base₂, keeps₂⟩ => ?_
  · refine Or.inr (Or.inr (Or.inr (Or.inl ⟨w, p, ?_, ?_, ?_, rfl⟩))) <;>
      simp [Bound, Term.getMapKeys_map, Term.mapLookup]
  exact maybe_send_dvc_post depth ⟨s₁, post₂, fun _ m => List.mem_append_left _ m, by rw [same]; rfl,
    by rw [same]; rfl, named₁.keep keeps₂ (by decide) (by decide) (by decide), _, base₂⟩

open Elixir.Vsr.Replica in
/-- The primary-inactivity timer: any replica but a normal primary starts a
view change for the next view (§6.1). -/
theorem timeout_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r : Term} {L : List Term} {C : Term} (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length C) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (effects : Bound "effects" r .nil) :
    Returns (Post ids p r s) («primary_inactivity_timeout_impl/1» (disp (depth + 2)) r) := by
  obtain ⟨E, rfl⟩ := abs.map
  unfold «primary_inactivity_timeout_impl/1»
  rw [normal_primary?_eq named abs, Except.ok_bind]
  by_cases np : (s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum
  · have yes := decide_eq_true np
    have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
    simp only [yes, boolTerm, member, Except.guard_ok]
    split
    · rename_i h; simp at h
    · simp only [Except.pure_eq_ok, Returns_ok]; exact ⟨s, PostAt.start abs mem effects⟩
  · have no := decide_eq_false np
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, boolTerm, member, Except.guard_ok, Term.true, abs.view, Except.pure_eq_ok, Except.ok_bind,
      Erlang.erlang.«+/2_integers»]
    have cast : ((s.procs p).viewNum : Int) + 1 = (((s.procs p).viewNum + 1 : Nat) : Int) := by omega
    rw [cast]
    refine (start_view_change_post depth named base abs effects (by omega) fun s₁ h =>
      Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl
        ⟨fun h' => np ⟨h'.1, h'.2.symm⟩, h⟩).mono fun _ h => h.post

open Elixir.Vsr.Replica in
theorem route_timeout (d : Dispatcher) (r : Term) :
    «route/2» d (.atom "primary_inactivity_timeout") r = «primary_inactivity_timeout_impl/1» d r := by
  unfold «route/2»; rfl

/-- A primary-inactivity timeout refines the model. -/
theorem timeout_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r r' effs : Term} {L : List Term} {C : Term} (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length C) (effects : Bound "effects" r .nil)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r (.atom "primary_inactivity_timeout") =
      .ok (.tuple #[r', effs])) :
    Refines ids p [] r r' effs :=
  refines_of_route (fun s abs mem _ => by
    rw [route_timeout]
    exact timeout_post depth named base abs mem effects) stepped

theorem member_ids {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) (q : Vrr.Replica c) :
    ∀ Q : List (Vrr.Replica c),
      Erlang.lists.«member/2» (ids q) (Term.list (Q.map ids)) = .ok (boolTerm (decide (q ∈ Q)))
  | [] => by simp [Term.list, Erlang.lists.«member/2», boolTerm, Term.false]
  | q' :: Q => by
    have exact := named.exact q q'
    simp only [Erlang.erlang.«=:=/2», Except.ok.injEq] at exact
    simp only [List.map_cons, Term.list, List.foldr_cons] at *
    unfold Erlang.lists.«member/2»
    have rest := member_ids named q Q
    by_cases same : q = q'
    · subst same
      simp only [decide_true, boolTerm] at exact
      split at exact
      · simp [*, boolTerm]
      · simp [Term.false] at exact
    · simp only [same, decide_false, boolTerm] at exact
      split at exact
      · simp [Term.true] at exact
      · rename_i h
        rw [if_neg h, rest]
        simp [same, boolTerm]

/-- Remembering the senders `Q'` of START-VIEW-CHANGEs of the view. -/
theorem PostAt.put_svcs {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term}
    {E : List (Term × Term)} (post : PostAt ids p r₀ s s' (.map E)) {Q' : List (Vrr.Replica c)} (nodup : Q'.Nodup)
    (sent : ∀ q ∈ Q', q ≠ p ∧ .startViewChange (s'.procs p).viewNum q.val ∈ s'.msgs) :
    PostAt ids p r₀ s s' (.map (Term.mapPut (.atom "start_view_changes") (Term.list (Q'.map ids)) E)) := by
  obtain ⟨steps, abs, ⟨-, ⟨O, oks, acked⟩, ⟨D, dvcs, held⟩⟩, fixed, L, effects, ok⟩ := post
  exact ⟨steps, abs.put _, ⟨⟨Q', Bound.put_same, nodup, sent⟩, ⟨O, oks.put (by decide), acked⟩,
    ⟨D, dvcs.put (by decide), held⟩⟩, fixed.put _, L, effects.put (by decide), ok⟩

open Elixir.Vsr.Replica in
/-- Counting a START-VIEW-CHANGE from `q` of the view, then sending
DO-VIEW-CHANGE once there are `f` (§6.2). -/
theorem count_svc_post (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {s : Vrr.Sys c Term} {v : Term} {L : List Term} {w : Nat} (live : Live (disp (depth + 2)) ids p r₀ L w s v)
    (sent : .startViewChange w q.val ∈ s.msgs) :
    Returns (Live (disp (depth + 2)) ids p r₀ L w s) («count_start_view_change/2» (disp (depth + 2)) v (ids q)) := by
  obtain ⟨s', post, grow, view, vc, named, C, base⟩ := live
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
      Returns (Live (disp (depth + 2)) ids p r₀ L w s) (do
        let _22 ← Except.guard (Erlang.erlang.«is_map/1» (Term.map E))
          (fun _ => Erlang.maps.«update/3» (Term.atom "start_view_changes") X (Term.map E))
          fun _ => Except.error (Exception.error (Term.tuple #[Term.atom "badmap", Term.map E]))
        «maybe_send_do_view_change/1» (disp (depth + 2)) _22) := by
    rintro X rfl
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    obtain ⟨S, votes⟩ := base.votes
    rw [update_bound votes, Except.ok_bind]
    exact maybe_send_dvc_post depth ⟨s', post.put_svcs nodup' sent', grow, view, vc, named.put _, _,
      base.put_votes _⟩
  by_cases hq : q = p ∨ q ∈ Q
  · have := decide_eq_true hq
    simp only [this, boolTerm]
    exact put _ (by simp [Q', hq])
  · have := decide_eq_false hq
    simp only [this, boolTerm]
    exact put _ (by simp [Q', hq, Term.list])

/-- The event START-VIEW-CHANGE `w, q`. -/
structure SvcEvent (ids : Vrr.Replica c → Term) (e : Term) (w : Nat) (q : Vrr.Replica c) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.StartViewChange")
  view : Bound "view" e (.integer w)
  replica : Bound "replica" e (ids q)

open Elixir.Vsr.Replica in
theorem svc_post (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {w : Nat} {L : List Term} {C : Term} (event : SvcEvent ids e w q)
    (named : Named (disp (depth + 2)) ids p r) (base : Base r L L.length C) (abs : Abs r (s.procs p))
    (mem : Mem ids p r s) (effects : Bound "effects" r .nil) (sent : .startViewChange w q.val ∈ s.msgs) :
    Returns (Post ids p r s) («start_view_change_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «start_view_change_impl/2»
  simp only [event.struct, event.view, event.replica, abs.view, abs.status, Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«>/2_integers», Erlang.erlang.«==/2_integers»]
  by_cases later : (s.procs p).viewNum < w
  · have : ((s.procs p).viewNum : Int) < w := by omega
    simp only [this, ↓reduceIte, Term.true]
    refine Returns.bind (start_view_change_post depth named base abs effects later fun s₁ h =>
      Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl ⟨w, Or.inl ⟨q.val, sent⟩, h⟩)
      fun v live => ?_
    exact (count_svc_post depth live sent).mono fun _ h => h.post
  · have : ¬ ((s.procs p).viewNum : Int) < w := by omega
    simp only [this, ↓reduceIte, Term.false]
    by_cases current : w = (s.procs p).viewNum ∧ (s.procs p).status = .viewChange
    · obtain ⟨rfl, vc⟩ := current
      simp only [vc, statusTerm_viewChange, status_eq, ↓reduceIte, Term.true, Except.andAlso_true]
      exact (count_svc_post depth ⟨s, PostAt.start abs mem effects, fun _ h => h, rfl, vc, named, C, base⟩
        sent).mono fun _ h => h.post
    · by_cases hv : w = (s.procs p).viewNum
      · have hs : (s.procs p).status ≠ .viewChange := fun h => current ⟨hv, h⟩
        simp only [hv, ↓reduceIte, Term.true, Except.andAlso_true, statusTerm_viewChange, status_eq, hs,
          Except.ok_bind, Term.false, Except.pure_eq_ok, Returns_ok]
        exact ⟨s, PostAt.start abs mem effects⟩
      · have : ¬ (w : Int) = (s.procs p).viewNum := by omega
        simp only [this, ↓reduceIte, Except.andAlso_false, Except.ok_bind, Except.pure_eq_ok, Returns_ok]
        exact ⟨s, PostAt.start abs mem effects⟩

open Elixir.Vsr.Replica in
theorem route_svc (depth : Nat) {ids : Vrr.Replica c → Term} {r e : Term} {w : Nat} {q : Vrr.Replica c}
    (event : SvcEvent ids e w q) :
    «route/2» (disp (depth + 2)) e r = «start_view_change_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on START-VIEW-CHANGE `w` from `q` refines the model, given that
message is on the network. -/
theorem svc_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {r e r' effs : Term} {w : Nat} {L : List Term} {C : Term} (event : SvcEvent ids e w q)
    (named : Named (disp (depth + 2)) ids p r) (base : Base r L L.length C) (effects : Bound "effects" r .nil)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    Refines ids p [.startViewChange w q.val] r r' effs :=
  refines_of_route (fun s abs mem known => by
    rw [route_svc depth event]
    exact svc_post depth event named base abs mem effects (known _ (by simp))) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
