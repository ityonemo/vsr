module

public import Refine.DvcPick

@[expose] public section

/-! A step on DO-VIEW-CHANGE refines the model: a later view starts a view
change (`higherViewChange`), and the new primary, with DO-VIEW-CHANGEs from
`f + 1` replicas, its own among them, starts the view (`startView`) (§6.3). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

theorem Pairs.of_forall {α β : Type} {R : α → β → Prop} :
    ∀ {l : List α}, (∀ a ∈ l, ∃ b, R a b) → ∃ bs, Pairs R l bs
  | [], _ => ⟨[], .nil⟩
  | a :: l, h => by
    obtain ⟨b, hb⟩ := h a List.mem_cons_self
    obtain ⟨bs, hbs⟩ := Pairs.of_forall (l := l) fun x hx => h x (List.mem_cons_of_mem _ hx)
    exact ⟨b :: bs, .cons hb hbs⟩

theorem Pairs.length {α β : Type} {R : α → β → Prop} : ∀ {l : List α} {bs : List β},
    Pairs R l bs → l.length = bs.length
  | _, _, .nil => rfl
  | _, _, .cons _ rest => by simp [Pairs.length rest]

theorem Pairs.mem_right {α β : Type} {R : α → β → Prop} : ∀ {l : List α} {bs : List β} {b : β},
    Pairs R l bs → b ∈ bs → ∃ a ∈ l, R a b
  | _, _, _, .nil, h => by simp at h
  | _, _, _, .cons hab rest, h => by
    rcases List.mem_cons.mp h with rfl | h
    · exact ⟨_, List.mem_cons_self, hab⟩
    · obtain ⟨a, ha, r⟩ := Pairs.mem_right rest h
      exact ⟨a, List.mem_cons_of_mem _ ha, r⟩

theorem Pairs.mem_left {α β : Type} {R : α → β → Prop} : ∀ {l : List α} {bs : List β} {a : α},
    Pairs R l bs → a ∈ l → ∃ b ∈ bs, R a b
  | _, _, _, .nil, h => by simp at h
  | _, _, _, .cons hab rest, h => by
    rcases List.mem_cons.mp h with rfl | h
    · exact ⟨_, List.mem_cons_self, hab⟩
    · obtain ⟨b, hb, r⟩ := Pairs.mem_left rest h
      exact ⟨b, List.mem_cons_of_mem _ hb, r⟩

theorem Pairs.map_left {α γ β : Type} {R : α → β → Prop} {S : γ → β → Prop} (f : α → γ)
    (h : ∀ a b, R a b → S (f a) b) : ∀ {l : List α} {bs : List β}, Pairs R l bs → Pairs S (l.map f) bs
  | _, _, .nil => .nil
  | _, _, .cons hab rest => .cons (h _ _ hab) (Pairs.map_left f h rest)

/-- A remembered DO-VIEW-CHANGE: the model message of its value, sent by the
replica its key names. -/
def KvRel (ids : Vrr.Replica c → Term) (w : Nat) (msgs : List (Vrr.Msg Term)) (kv : Term × Term)
    (M : Vrr.Msg Term) : Prop :=
  DvcRel ids w msgs kv.2 M ∧ ∃ q : Vrr.Replica c, kv.1 = ids q ∧ Vrr.dvcSender M = q.val

/-- Different keys of a map are different senders. -/
theorem senders_nodup {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) {w : Nat} {msgs : List (Vrr.Msg Term)} :
    ∀ {l : List (Term × Term)} {Q : List (Vrr.Msg Term)}, Pairs (KvRel ids w msgs) l Q →
      l.Pairwise (fun a b => Term.compareExact (Term.fuel a.1 b.1) a.1 b.1 ≠ .eq) →
      (Q.map Vrr.dvcSender).Nodup
  | _, _, .nil, _ => List.nodup_nil
  | a :: l, M :: Q, .cons ⟨_, q, ha, hs⟩ rest, pw => by
    obtain ⟨head, tail⟩ := List.pairwise_cons.mp pw
    refine List.nodup_cons.mpr ⟨fun m => ?_, senders_nodup named rest tail⟩
    obtain ⟨M', hM', same⟩ := List.mem_map.mp m
    obtain ⟨a', ha', -, q', ha'', hs'⟩ := rest.mem_right hM'
    have : q' = q := Fin.ext (by rw [← hs', ← hs, same])
    subst this
    exact head a' ha' (by rw [ha, ha'']; exact Term.compareExact_self _)

theorem le_foldl_max : ∀ (l : List Nat) (a k : Nat), k ∈ l ∨ k ≤ a → k ≤ l.foldl max a
  | [], a, k, h => by simpa using h
  | x :: l, a, k, h => by
    simp only [List.foldl_cons]
    refine le_foldl_max l (max a x) k ?_
    rcases h with h | h
    · rcases List.mem_cons.mp h with rfl | h
      · exact .inr (Nat.le_max_right _ _)
      · exact .inl h
    · exact .inr (Nat.le_trans h (Nat.le_max_left _ _))

/-- The replica's map as the new primary starts the view. -/
def startedMap (E : List (Term × Term)) (n w : Term) : List (Term × Term) :=
  Term.mapPut (.atom "start_view_changes") .nil (Term.mapPut (.atom "do_view_changes") (.map [])
    (Term.mapPut (.atom "last_normal_view") w (Term.mapPut (.atom "status") (.atom "normal")
      (Term.mapPut (.atom "op_number") n E))))

/-- The replica `v` of `p` has started view `w` as its primary (§6.3): it is
in `w`, in status normal, with op-number that of the log it sent to every
other replica in START-VIEW. -/
def Started (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (w : Nat) (v : Term) : Prop :=
  Bound "view_number" v (.integer w) ∧ Bound "status" v (statusTerm .normal) ∧
    ∃ m cmds K, (∀ to, MsgAbs ids to m (.startView w cmds K)) ∧ Bound "op_number" v (.integer cmds.length) ∧
      ∀ x, x ≠ p → Has (sendTerm (ids x) m) v

theorem Started.put_effects {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {w : Nat}
    {E : List (Term × Term)} {L : List Term} (st : Started ids p w (.map E))
    (effects : Bound "effects" (.map E) (Term.list L)) (x : Term) :
    Started ids p w (.map (Term.mapPut (.atom "effects") (Term.list (x :: L)) E)) := by
  obtain ⟨view, status, m, cmds, K, abs, op, has⟩ := st
  exact ⟨view.put (by decide), status.put (by decide), m, cmds, K, abs, op.put (by decide),
    fun q hq => (has q hq).grow (grows_emit effects x)⟩

theorem started_emit {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {w : Nat}
    {E : List (Term × Term)} {L : List Term} {x : Term} (st : Started ids p w (.map E))
    (effects : Bound "effects" (.map E) (Term.list L)) :
    Returns (Started ids p w) (Elixir.Vsr.Replica.«emit/2» (.map E) x) := by
  rw [emit_eq effects, Returns_ok]
  exact st.put_effects effects x

/-- What the new primary did with the DO-VIEW-CHANGEs it has (§6.3): nothing,
when it has not those of `f + 1` replicas, its own among them; else it
started the view. -/
def StartDid (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (w : Nat) (r v : Term) : Prop :=
  (v = r ∧ ∀ D, Bound "do_view_changes" r (.map D) →
      ¬ (c.f < (Term.mapEntries D).length ∧ (Term.mapLookup D (ids p)).isSome = true)) ∨ Started ids p w v

open Elixir.Vsr.Replica in
/-- §6.3: the new primary, in view change, starts the view once it has
DO-VIEW-CHANGEs from `f + 1` replicas, its own among them. Its own carries a
commit-number at least its own (`own`, an invariant of the model). -/
theorem maybe_start_view_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {E : List (Term × Term)} {L : List Term}
    (post : PostAt A ids p r₀ s s' (.map E)) (named : Named (disp (depth + 2)) ids p (.map E))
    (base : Base (.map E) L L.length (.integer (s'.procs p).commitNum))
    (vc : (s'.procs p).status = .viewChange) (pr : Vrr.primary c (s'.procs p).viewNum = p)
    (own : ∀ log lnv k, .doViewChange (s'.procs p).viewNum log lnv k p.val ∈ s'.msgs →
      (s'.procs p).commitNum ≤ k) (reach : Vrr.Reachable s') {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s' ∧ Begun r₀) :
    Ret G (fun v => Post A ids p r₀ s v ∧ StartDid ids p (s'.procs p).viewNum (.map E) v)
      («maybe_start_view/1» (disp (depth + 2)) (.map E)) := by
  obtain ⟨steps, abs, mem, fixed₀, X₀, effects₀, sends₀⟩ := post
  obtain ⟨D, dvcs, held⟩ := mem.dvcs
  have fdiv : Erlang.erlang.«div/2» (.integer ((c.n : Int) - 1)) (.integer 2) = .ok (.integer c.f) := by
    have n_eq : (c.n : Int) = 2 * c.f + 1 := by simp [Vrr.Config.n]
    rw [Erlang.erlang.«div/2_nonneg» _ _ (by omega) (by decide)]
    congr 2; omega
  unfold «maybe_start_view/1»
  simp only [dvcs, named.size, named.self, Erlang.maps.«values/1», Erlang.erlang.«length/1_list»,
    Erlang.erlang.«-/2_integers», fdiv, Erlang.erlang.«>/2_integers», Erlang.erlang.«is_map_key/2»,
    Except.pure_eq_ok, Except.ok_bind]
  let ps := s'.procs p
  let w := ps.viewNum
  have cond : ∀ b : Bool, Except.andAlso
      (Except.ok (if (c.f : Int) < ((Term.mapEntries D).map Prod.snd).length then Term.true else Term.false))
      (Except.ok (if (Term.mapLookup D (ids p)).isSome = true then Term.true else Term.false)) b =
      .ok (boolTerm (decide (c.f < ((Term.mapEntries D).map Prod.snd).length ∧
        (Term.mapLookup D (ids p)).isSome = true))) := by
    intro b
    by_cases h1 : c.f < (Term.mapEntries D).length <;>
      by_cases h2 : (Term.mapLookup D (ids p)).isSome = true <;>
      simp [h1, h2, boolTerm, Term.true, Term.false, Int.ofNat_lt, List.length_map]
  rw [cond]
  by_cases go : c.f < ((Term.mapEntries D).map Prod.snd).length ∧ (Term.mapLookup D (ids p)).isSome = true
  case neg =>
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [decide_eq_false go, boolTerm, member, Except.ok_bind, Except.guard_ok, Term.true, Ret_ok]
    refine ⟨⟨s', steps, abs, mem, fixed₀, X₀, effects₀, sends₀⟩, .inl ⟨rfl, fun D' h => ?_⟩⟩
    obtain rfl : D' = D := by have := bound_same h dvcs; simpa using this
    simpa [List.length_map] using go
  have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
  simp only [decide_eq_true go, boolTerm, member, Except.ok_bind, Except.guard_ok]
  split
  · rename_i h; simp at h
  -- The remembered DO-VIEW-CHANGEs are the model messages `Q`.
  obtain ⟨Q, pairs⟩ : ∃ Q, Pairs (KvRel ids w s'.msgs) (Term.mapEntries D) Q :=
    Pairs.of_forall fun kv hkv => by
      obtain ⟨q, log, lnv, k, hk, ma, inm⟩ := held kv (Term.mem_of_mem_mapEntries hkv)
      obtain ⟨L, q', hq', at_⟩ := MsgAbs.dvc ma
      have : q' = q := Fin.ext hq'
      subst this
      exact ⟨_, ⟨L, log, lnv, k, q', rfl, at_, inm⟩, q', hk, rfl⟩
  have pairsT : Pairs (DvcRel ids w s'.msgs) ((Term.mapEntries D).map Prod.snd) Q :=
    pairs.map_left Prod.snd fun _ _ h => h.1
  have count := pairs.length
  -- Its best log and largest commit-number.
  refine Ret.bind (Q := fun b => ∃ Mb, DvcRel ids w s'.msgs b Mb ∧ Mb ∈ Q ∧ ∀ M ∈ Q, RankLE (rank M) (rank Mb))
    (Yields.ret ?_) fun b ⟨Mb, relb, inQ, best⟩ => ?_
  · unfold «best_do_view_change/1»
    generalize hms : (Term.mapEntries D).map Prod.snd = ms at pairsT
    cases pairsT with
    | nil =>
      have := go.1
      simp only [List.length_map] at this
      rw [count] at this
      simp at this
    | cons h₁ rest =>
      simp only [Term.list_cons, Except.pure_eq_ok, Except.ok_bind]
      unfold Elixir.Enum.«reduce/3»
      simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
      refine (best_fold (depth + 2) _ _ _ _ rest h₁).mono ?_
      rintro b ⟨Mb, rel, which, above, all⟩
      refine ⟨Mb, rel, ?_, fun M hM => ?_⟩
      · rcases which with rfl | h
        · exact List.mem_cons_self
        · exact List.mem_cons_of_mem _ h
      · rcases List.mem_cons.mp hM with rfl | h
        · exact above
        · exact all M h
  unfold Elixir.Enum.«reduce/3»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  refine Ret.bind (Yields.ret (commit_fold (depth + 2) _ Q 0 pairsT)) fun K hK => ?_
  subst hK
  let K := (Q.map Vrr.dvcCommit).foldl max 0
  obtain ⟨Lb, cmds, lnvb, kb, qb, rfl, atb, inb⟩ := relb
  have hlb := atb.entries.length
  simp only [atb.log, abs.view, Erlang.erlang.«length/1_list», Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  -- The model's START-VIEW step.
  have quorum : c.f + 1 ≤ Q.length := by
    have := go.1; simp only [List.length_map] at this; omega
  have inQ' : ∀ M ∈ Q, M ∈ s'.msgs ∧ Vrr.isDoViewChangeFor w M = true := fun M hM => by
    obtain ⟨kv, -, ⟨L', cmds', l', k', q', rfl, -, inm⟩, -⟩ := pairs.mem_right hM
    exact ⟨inm, by simp [Vrr.isDoViewChangeFor]⟩
  have nodup : (Q.map Vrr.dvcSender).Nodup := senders_nodup named pairs (Term.mapEntries_distinct D)
  -- Its own DO-VIEW-CHANGE is among them.
  obtain ⟨Mp, inMp, senderp, commitp⟩ : ∃ M ∈ Q, Vrr.dvcSender M = p.val ∧
      (s'.procs p).commitNum ≤ Vrr.dvcCommit M := by
    obtain ⟨v, found⟩ := Option.isSome_iff_exists.mp go.2
    rw [← Term.mapLookup_mapEntries] at found
    obtain ⟨e, he, same, -⟩ := lookup_mem found
    obtain ⟨M, hM, ⟨L', cmds', l', k', q', rfl, -, inm⟩, q, hq, hs⟩ := pairs.mem_left he
    rw [hq] at same
    have := ids_of_exact named same
    subst this
    simp only [Vrr.dvcSender] at hs
    have : q' = p := Fin.ext hs
    subst this
    exact ⟨_, hM, rfl, own _ _ _ inm⟩
  have C_le : (s'.procs p).commitNum ≤ K :=
    Nat.le_trans commitp (le_foldl_max _ 0 _ (.inl (List.mem_map.mpr ⟨Mp, inMp, rfl⟩)))
  -- The code's start of the view.
  let v₁ := Term.map (startedMap E (.integer Lb.length) (.integer w))
  have hop := base.op
  have hst := abs.status
  have hlnv := abs.lnv
  obtain ⟨Qs, hsvcs, -⟩ := mem.svcs
  refine Ret.bind (Q := fun x => x = v₁) (Yields.ret ?_) fun _ same => ?_
  · iterate 4 (refine yields_update_then ?_ ?_; · refine Exists.intro ?_ ?_; rotate_left; puts)
    refine yields_update ?_ rfl
    refine Exists.intro ?_ ?_; rotate_left; puts
  subst same
  let v₂ := Term.map (Term.mapPut (.atom "log_write") (.tuple #[.atom "replace", Term.list Lb])
    (Term.mapPut (.atom "log") (Term.list Lb) (startedMap E (.integer Lb.length) (.integer w))))
  refine Ret.bind (Q := fun x => x = v₂) (Ret.intro ?_ fun g => ?_) fun _ same => ?_
  · unfold «replace_log/2»
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    refine update_then ?_
    exact update_returns rfl
  · obtain ⟨W, hw⟩ := fixed₀.write (strict g).2
    have hlog := base.log
    unfold «replace_log/2»
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    refine yields_update_then ?_ (yields_update ?_ rfl)
    · refine Exists.intro ?_ ?_; rotate_left; puts
    · refine Exists.intro ?_ ?_; rotate_left; puts
  subst same
  have base₁ : Base v₁ L Lb.length (.integer ps.commitNum) := by
    simp only [v₁, startedMap]
    exact ((((base.put_op _).put).put).put_dvcs []).put_votes []
  have base₂ : Base v₂ Lb Lb.length (.integer ps.commitNum) := (base₁.put_log _).put
  have quiet₂ : Quiet installKeys v₁ v₂ :=
    (Quiet.put (by simp [installKeys])).trans (Quiet.put (by simp [installKeys]))
  obtain ⟨T, Lt, tb, lb, okT⟩ := abs.table
  have tb₂ : Bound "client_table" v₂ (.map T) := by
    simp only [v₂, startedMap]
    repeat (refine Bound.put ?_ (by decide))
    exact tb
  let ps₁ : Vrr.ProcState Term :=
    { ps with
      status := .normal
      log := cmds
      commitNum := K
      lastNormalView := w }
  let M : Vrr.Msg Term := .startView w cmds K
  let s₁ : Vrr.Sys c Term := ⟨Vrr.update s'.procs p ps₁, s'.msgs ++ [M]⟩
  have step : Vrr.Step p s' s₁ :=
    Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
      Or.inl ⟨vc, pr, Q, inQ', nodup, quorum, List.mem_map.mpr ⟨Mp, inMp, senderp⟩, cmds, lnvb, kb, qb.val,
        inQ, fun log₂ lnv₂ k₂ j₂ h => by
          have := best _ h
          simp only [rank, RankLE] at this
          omega, rfl, rfl⟩
  have same : s₁.procs p = ps₁ := by simp [s₁, Vrr.update]
  -- The new log keeps the committed prefix (M2), and the commit-number is within it.
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  have logC : ps.commitNum ≤ ps.log.length := inv.commit_le p
  have K_le : K ≤ cmds.length := by
    obtain ⟨VL₁, inv₁⟩ := Vrr.reachable_inv (.step reach ⟨p, .inl step⟩)
    obtain ⟨-, -, -, le, -⟩ := inv₁.msg_inv M (by simp [s₁])
    exact le
  have pre₁ : Vrr.committed ps <+: cmds.take K := by
    have := (Vrr.monotone reach ⟨p, .inl step⟩ p).2.2; rwa [same] at this
  have keptC : cmds.take ps.commitNum = Vrr.committed ps := by
    have lenC : (Vrr.committed ps).length = ps.commitNum := by
      simp only [Vrr.committed, List.length_take]; exact Nat.min_eq_left logC
    have h := List.prefix_iff_eq_take.mp pre₁
    rw [lenC, List.take_take] at h
    rw [h, Nat.min_eq_left C_le]
  have exec₂ : ExecOk v₂ (cmds.take ps.commitNum) := by
    rw [keptC]
    simp only [v₂, startedMap]
    iterate 7 refine ExecOk.put ?_
    exact abs.exec
  have view₁ : Bound "view_number" v₁ (.integer w) := by
    simp only [v₁, startedMap]; iterate 5 refine Bound.put ?_ (by decide)
    exact abs.view
  have status₁ : Bound "status" v₁ (statusTerm .normal) := by
    simp only [v₁, startedMap, statusTerm]; iterate 3 refine Bound.put ?_ (by decide)
    exact Bound.put_same
  have lnv₁ : Bound "last_normal_view" v₁ (.integer w) := by
    simp only [v₁, startedMap]; iterate 2 refine Bound.put ?_ (by decide)
    exact Bound.put_same
  have dvc₁ : Bound "do_view_change_sent" v₁ (boolTerm ps.dvcSent) := by
    simp only [v₁, startedMap]; iterate 5 refine Bound.put ?_ (by decide)
    exact abs.dvc
  have effects₁ : Bound "effects" v₁ (Term.list X₀) := by
    simp only [v₁, startedMap]; iterate 5 refine Bound.put ?_ (by decide)
    exact effects₀
  have named₁ : Named (disp (depth + 2)) ids p v₁ := by
    simp only [v₁, startedMap]
    iterate 5 refine Named.put _ ?_
    exact named
  refine Ret.bind (Yields.ret ((rebuild_table (depth + 2) base₂ tb₂ (TableOk.shape okT)
    (LogAbs.keyed atb.entries)).and_returns (rebuild_keeps (depth + 2) base₂ (by omega))))
    fun v₃ ⟨⟨T₃, tb₃, ok₃, from₃⟩, base₃, keeps₃⟩ => ?_
  have exec₃ : ExecOk v₃ (cmds.take ps.commitNum) :=
    exec₂.transfer (fun I h => keeps₃ _ (by decide) _ h) tb₂ tb₃ from₃
  have quiet₃ : Quiet installKeys v₁ v₃ :=
    quiet₂.trans ((Quiet.of_keeps keeps₃ (by decide)).mono (by simp [installKeys]))
  let R : Term → Term → Prop := fun client m => Answers client m (Vrr.committed ps₁)
  have kept₃ : ∀ key x, key ≠ "client_table" → key ≠ "log" → key ≠ "log_write" → Bound key v₁ x →
      Bound key v₃ x := fun key x h1 h2 h3 h =>
    keeps₃ _ (by simp [h1]) _ ((h.put (by simpa using h2.symm)).put (by simpa using h3.symm))
  refine Ret.bind (apply_committed2_exec depth base₃ atb.entries tb₃ ok₃ exec₃ K (by omega)
    (strict := fun g => StrictCommit.of (named₁.keep (ks := ["client_table", "log", "log_write"])
      (fun key hk x h => kept₃ key x (by simp_all) (by simp_all) (by simp_all) h))
      (kept₃ _ _ (by decide) (by decide) (by decide) view₁) (kept₃ _ _ (by decide) (by decide) (by decide) status₁)
      (by decide) fun x hx => (strict g).1.msg inb x (by simpa [Vrr.Msg.cmds] using hx)))
    fun v₄ ⟨base₄, quiet₄, ⟨T₄, tb₄, ok₄⟩, exec₄⟩ => ?_
  have maxK : max (ps.commitNum : Int) (K : Int) = (K : Int) := Int.max_eq_right (Int.ofNat_le.mpr C_le)
  have maxK' : max ps.commitNum K = K := Nat.max_eq_right C_le
  simp only [maxK, maxK'] at base₄ quiet₄ exec₄
  replace quiet₄ : Loud R committedKeys v₃ v₄ := quiet₄
  replace exec₄ : ExecOk v₄ (Vrr.committed ps₁) := exec₄
  have quiet : Loud R installKeys v₁ v₄ :=
    (quiet₃.loud R).trans (quiet₄.mono fun key h => by
      simp only [committedKeys, installKeys, List.mem_cons, List.not_mem_nil, or_false] at h ⊢
      rcases h with h | h | h <;> simp [h])
  have keep : ∀ key x, key ∉ "effects" :: installKeys → Bound key v₁ x → Bound key v₄ x :=
    fun key x hk h => quiet.1 key hk x h
  have abs₄ : Abs v₄ ps₁ :=
    ⟨keep _ _ (by simp [installKeys]) view₁, keep _ _ (by simp [installKeys]) status₁, by simp [ps₁],
      ⟨Lb, base₄.log, atb.entries⟩, base₄.commit, keep _ _ (by simp [installKeys]) lnv₁,
      keep _ _ (by simp [installKeys]) dvc₁,
      op_bound base₄.op atb.entries rfl, ⟨T₄, _, tb₄, base₄.log, ok₄⟩, exec₄⟩
  have named₄ : Named (disp (depth + 2)) ids p v₄ := named₁.keep quiet.1 (by simp [installKeys])
    (by simp [installKeys]) (by simp [installKeys])
  obtain ⟨-, ⟨O, oks, acked⟩, -⟩ := mem
  have mem₄ : Mem ids p v₄ s₁ := by
    refine Mem.mono (s := s') ⟨⟨[], keep _ _ (by simp [installKeys]) ?_, List.nodup_nil, by simp⟩,
      ⟨O, keep _ _ (by simp [installKeys]) ?_, acked⟩, ⟨[], keep _ _ (by simp [installKeys]) ?_, by simp⟩⟩
      (by rw [same]) fun _ h => List.mem_append_left _ h
    · simp only [v₁, startedMap]; exact Bound.put_same
    · simp only [v₁, startedMap]; iterate 5 refine Bound.put ?_ (by decide)
      exact oks
    · simp only [v₁, startedMap]; refine Bound.put ?_ (by decide); exact Bound.put_same
  obtain ⟨X, effects₄, quietX⟩ := quiet.2 _ effects₁
  have fixed₁ : Fixed r₀ v₁ := by
    simp only [v₁, startedMap]
    repeat (refine Fixed.put _ ?_)
    exact fixed₀
  have post₄ : PostAt A ids p r₀ s s₁ v₄ :=
    ⟨Steps.snoc steps step (Vrr.CmdsKept.of_msgs step (by intro _ _ _ _ h; simp [s₁] at h)).from,
      by rw [same]; exact abs₄, mem₄, ((Fixed.replace Lb fixed₁.1).keep keeps₃).keep quiet₄.1,
      _, effects₄,
      by rw [same]; exact (sends₀.mono (fun _ h => List.mem_append_left _ h) pre₁).loud quietX⟩
  obtain ⟨E₄, rfl⟩ := base₄.map
  simp only [abs₄.view, base₄.log, base₄.op, base₄.commit, Except.pure_eq_ok, Except.ok_bind]
  refine Ret.bind (Yields.ret (broadcast_did (depth + 2) post₄ base₄ named₄ (M := M) (fun to => ?_) (by simp [s₁])))
    fun v₅ ⟨post₅, _, keeps₅, _, m, mabs, has₅⟩ => ?_
  · refine Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl ⟨w, Lb, cmds, K, ?_, ?_, ?_, atb.entries, ?_, ?_, rfl⟩))))) <;>
      simp [Bound, Term.getMapKeys_map, Term.mapLookup, ps₁, hlb, w]
  have named₅ := named₄.keep keeps₅ (by simp [emitKeys]) (by simp [emitKeys]) (by simp [emitKeys])
  have started₅ : Started ids p w v₅ := ⟨keeps₅ _ (by decide) _ abs₄.view, keeps₅ _ (by decide) _ abs₄.status,
    m, cmds, K, mabs, by rw [← hlb]; exact keeps₅ _ (by decide) _ base₄.op, has₅⟩
  obtain ⟨E₅, rfl⟩ := post₅.2.1.map
  obtain ⟨X₅, effects₅, -⟩ := post₅.2.2.2.2
  have post₆ := reset_timer_post post₅ named₅
  rw [reset_timer_eq named₅ post₅.2.1 effects₅, Yields_ok] at post₆
  rw [reset_timer_eq named₅ post₅.2.1 effects₅, Except.ok_bind]
  exact Yields.ret <| ((emit_other post₆ ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h,
    fun _ _ h => by simp at h⟩).and_returns (started_emit (started₅.put_effects effects₅ _) Bound.put_same)).mono
      fun _ ⟨h, st⟩ => ⟨h.post, .inr st⟩

/-- What the new primary's own DO-VIEW-CHANGE says, an invariant of the model:
in view change, the replica's commit-number is at most that of any
DO-VIEW-CHANGE it sent for its view. -/
def OwnDvc (p : Vrr.Replica c) (s : Vrr.Sys c Term) : Prop :=
  (s.procs p).status = .viewChange → ∀ log lnv k,
    .doViewChange (s.procs p).viewNum log lnv k p.val ∈ s.msgs → (s.procs p).commitNum ≤ k

/-- Remembering the DO-VIEW-CHANGEs `D'` of the view. -/
theorem PostAt.put_dvcs {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term}
    {E : List (Term × Term)} (post : PostAt A ids p r₀ s s' (.map E)) {D' : List (Term × Term)}
    (held : ∀ kv ∈ D', ∃ (q : Vrr.Replica c) (log : List Term) (lnv k : Nat), kv.1 = ids q ∧
      MsgAbs ids (ids p) kv.2 (.doViewChange (s'.procs p).viewNum log lnv k q.val) ∧
      .doViewChange (s'.procs p).viewNum log lnv k q.val ∈ s'.msgs) :
    PostAt A ids p r₀ s s' (.map (Term.mapPut (.atom "do_view_changes") (.map D') E)) := by
  obtain ⟨steps, abs, ⟨⟨Q, svcs, nodup, sent⟩, ⟨O, oks, acked⟩, -⟩, fixed, L, effects, ok⟩ := post
  exact ⟨steps, abs.put _, ⟨⟨Q, svcs.put (by decide), nodup, sent⟩, ⟨O, oks.put (by decide), acked⟩,
    ⟨D', Bound.put_same, held⟩⟩, fixed.put _, L, effects.put (by decide), ok⟩

/-- What the new primary, in view change in `w`, did with a DO-VIEW-CHANGE
from `q` (§6.3): it started the view, or it remembers `q`'s and those it had,
and is not yet due to start. -/
def DvcDid (ids : Vrr.Replica c → Term) (p q : Vrr.Replica c) (w : Nat) (r v : Term) : Prop :=
  Started ids p w v ∨ ∃ D', Bound "do_view_changes" v (.map D') ∧
    Bound "view_number" v (.integer w) ∧ Bound "status" v (statusTerm .viewChange) ∧
    (∀ D, Bound "do_view_changes" r (.map D) → ∀ k, (Term.mapLookup D k).isSome → (Term.mapLookup D' k).isSome) ∧
    (Term.mapLookup D' (ids q)).isSome ∧
    ¬ (c.f < (Term.mapEntries D').length ∧ (Term.mapLookup D' (ids p)).isSome = true)

open Elixir.Vsr.Replica in
theorem dvc_post (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {w lnv k : Nat} {cmds L : List Term} {C : Term}
    (event : MsgAbs ids (ids p) e (.doViewChange w cmds lnv k q.val))
    (named : Named (disp (depth + 2)) ids p r) (base : Base r L L.length C) (abs : Abs r (s.procs p))
    (mem : Mem ids p r s) (effects : Bound "effects" r .nil) (sent : .doViewChange w cmds lnv k q.val ∈ s.msgs)
    (own : ∀ s', Steps A p s s' → OwnDvc p s') (reachable : ∀ s', Steps A p s s' → Vrr.Reachable s') {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s ∧ Begun r) :
    Ret G (fun v => Post A ids p r s v ∧ (w = (s.procs p).viewNum → (s.procs p).status = .viewChange →
      p = Vrr.primary c w → DvcDid ids p q w r v)) («do_view_change_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨Le, q', hq', at_⟩ := MsgAbs.dvc event
  rw [show q' = q from Fin.ext hq'] at at_
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons at_.struct
  unfold «do_view_change_impl/2»
  simp only [at_.struct, at_.view, abs.view, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«>/2_integers»]
  -- `current`: the replica, moved to view `w` if that is later (§6.1).
  refine Ret.bind (Q := fun cur => ∃ s' L' C', PostAt A ids p (.map E) s s' cur ∧ Named (disp (depth + 2)) ids p cur ∧
      Base cur L' L'.length C' ∧ Steps A p s s' ∧ Vrr.CmdsKept s s' ∧ (∀ M ∈ s.msgs, M ∈ s'.msgs) ∧
      (w ≤ (s.procs p).viewNum → s' = s ∧ cur = .map E)) (Yields.ret ?_)
    fun cur ⟨s', L', C', post', named', base', steps', kept', grow, back⟩ => ?_
  · by_cases later : (s.procs p).viewNum < w
    · have : ((s.procs p).viewNum : Int) < w := by omega
      simp only [this, ↓reduceIte, Term.true]
      refine (start_view_change_post (A := A) depth named base abs mem effects later fun s₁ h =>
        Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl
          ⟨w, Or.inr ⟨cmds, lnv, k, q.val, sent⟩, h⟩).mono ?_
      rintro v ⟨s', post, kept, grow, -, -, named, C, base⟩
      exact ⟨s', L, C, post, named, base, post.1, kept, grow, fun h => absurd h (by omega)⟩
    · have : ¬ ((s.procs p).viewNum : Int) < w := by omega
      simp only [this, ↓reduceIte, Term.false, Yields_ok]
      exact ⟨s, L, C, PostAt.start abs mem effects, named, base, .refl, Vrr.CmdsKept.refl s, fun _ h => h,
        by simp⟩
  have abs' := post'.2.1
  obtain ⟨E', rfl⟩ := abs'.map
  have sent' := grow _ sent
  simp only [abs'.view, abs'.status, Erlang.erlang.«==/2_integers», statusTerm_viewChange, status_eq,
    primary?_eq named' abs', Except.pure_eq_ok, Except.ok_bind]
  let ps := s'.procs p
  let go : Prop := w = ps.viewNum ∧ ps.status = .viewChange ∧ p = Vrr.primary c ps.viewNum
  have cond : ∀ b₁ b₂ : Bool, Except.andAlso
      (Except.andAlso (Except.ok (if (w : Int) = (s'.procs p).viewNum then Term.true else Term.false))
        (Except.ok (if (s'.procs p).status = Vrr.Status.viewChange then Term.true else Term.false)) b₂)
      (Except.ok (boolTerm (decide (p = Vrr.primary c (s'.procs p).viewNum)))) b₁ =
      .ok (boolTerm (decide go)) := by
    intro b₁ b₂
    simp only [go, ps]
    by_cases h3 : p = Vrr.primary c (s'.procs p).viewNum
    · have e3 := decide_eq_true h3
      have g : (w = (s'.procs p).viewNum ∧ (s'.procs p).status = .viewChange ∧
          p = Vrr.primary c (s'.procs p).viewNum) ↔ (w = (s'.procs p).viewNum ∧
          (s'.procs p).status = .viewChange) := ⟨fun h => ⟨h.1, h.2.1⟩, fun h => ⟨h.1, h.2, h3⟩⟩
      simp only [e3, decide_eq_decide.mpr g]
      by_cases h1 : w = (s'.procs p).viewNum <;> by_cases h2 : (s'.procs p).status = .viewChange <;>
        simp [h1, h2, boolTerm, Term.true, Term.false] <;> omega
    · have e3 := decide_eq_false h3
      have g : ¬ (w = (s'.procs p).viewNum ∧ (s'.procs p).status = .viewChange ∧
          p = Vrr.primary c (s'.procs p).viewNum) := fun h => h3 h.2.2
      simp only [e3, decide_eq_false g]
      by_cases h1 : w = (s'.procs p).viewNum <;> by_cases h2 : (s'.procs p).status = .viewChange <;>
        simp [h1, h2, boolTerm, Term.true, Term.false] <;> omega
  rw [cond]
  by_cases accepted : go
  case neg =>
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [decide_eq_false accepted, boolTerm, member, Except.ok_bind, Except.guard_ok, Term.true,
      Ret_ok]
    refine ⟨⟨s', post'⟩, fun hw vc pr => absurd ?_ accepted⟩
    obtain ⟨rfl, -⟩ := back (by omega)
    exact ⟨hw, vc, hw ▸ pr⟩
  have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
  simp only [decide_eq_true accepted, boolTerm, member, Except.ok_bind, Except.guard_ok]
  split
  · rename_i h; simp at h
  obtain ⟨hw, vc, pr⟩ := accepted
  obtain ⟨D, dvcs, held⟩ := post'.2.2.1.dvcs
  simp only [dvcs, at_.sender, Except.pure_eq_ok, Except.ok_bind]
  -- At most one DO-VIEW-CHANGE per sender.
  have entry : ∀ kv ∈ Term.mapPut (ids q) (.map Ev) D, ∃ (q' : Vrr.Replica c) (log : List Term) (lnv' k' : Nat),
      kv.1 = ids q' ∧ MsgAbs ids (ids p) kv.2 (.doViewChange (s'.procs p).viewNum log lnv' k' q'.val) ∧
      .doViewChange (s'.procs p).viewNum log lnv' k' q'.val ∈ s'.msgs := fun kv hkv => by
    rcases mem_mapPut hkv with h | ⟨h2, same, h1⟩
    · exact held kv h
    · refine ⟨q, cmds, lnv, k, ?_, by rw [h2, ← hw]; exact event, by rw [← hw]; exact sent'⟩
      rcases h1 with h1 | ⟨e', he', h1⟩
      · exact h1
      · obtain ⟨q'', -, -, -, hq'', -⟩ := held e' he'
        rw [← h1, hq''] at same ⊢
        rw [ids_of_exact named' same]
  have put : ∀ D' : List (Term × Term), (∀ kv ∈ D', ∃ (q' : Vrr.Replica c) (log : List Term) (lnv' k' : Nat),
      kv.1 = ids q' ∧ MsgAbs ids (ids p) kv.2 (.doViewChange (s'.procs p).viewNum log lnv' k' q'.val) ∧
      .doViewChange (s'.procs p).viewNum log lnv' k' q'.val ∈ s'.msgs) →
      (∀ k, (Term.mapLookup D k).isSome → (Term.mapLookup D' k).isSome) → (Term.mapLookup D' (ids q)).isSome →
      Ret G (fun v => Post A ids p (.map E) s v ∧ (w = (s.procs p).viewNum → (s.procs p).status = .viewChange →
        p = Vrr.primary c w → DvcDid ids p q w (.map E) v)) (do
        let x ← Except.guard (Erlang.erlang.«is_map/1» (Term.map E'))
          (fun _ => Erlang.maps.«update/3» (Term.atom "do_view_changes") (.map D') (Term.map E'))
          fun _ => Except.error (Exception.error (Term.tuple #[Term.atom "badmap", Term.map E']))
        «maybe_start_view/1» (disp (depth + 2)) x) := fun D' held' sub has => by
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    rw [update_bound dvcs, Except.ok_bind]
    have hC : C' = .integer (s'.procs p).commitNum := bound_unique base'.commit abs'.commit
    subst hC
    refine (maybe_start_view_post depth (post'.put_dvcs held') (named'.put _) (base'.put_dvcs D') vc pr.symm
      (fun log lnv k h => own s' steps' vc log lnv k h) (reachable s' steps') fun g => ⟨kept' _ (strict g).1,
        (strict g).2⟩).mono fun v ⟨post, did⟩ => ⟨post, fun hw' vc' _ => ?_⟩
    obtain ⟨rfl, same⟩ := back (by omega)
    cases same
    rcases did with ⟨rfl, idle⟩ | started
    · exact .inr ⟨D', Bound.put_same, by rw [hw']; exact abs.view.put (by decide),
        by rw [← vc']; exact abs.status.put (by decide), fun D₀ h₀ k hk => by
        obtain rfl : D₀ = D := by have := bound_same h₀ dvcs; simpa using this
        exact sub k hk, has, idle D' Bound.put_same⟩
    · exact .inl (hw ▸ started)
  unfold Elixir.Map.«put_new/3»
  simp only [Term.getMapKeys_single]
  cases found : Term.mapLookup D (ids q) with
  | some v => exact put D held (fun _ h => h) (by simp [found])
  | none =>
    simp only [Option.toList, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, Erlang.maps.«put/3»,
      Except.ok_bind]
    refine put _ entry (fun k hk => ?_) ?_
    · rw [Term.mapLookup_mapPut]; split
      · rfl
      · exact hk
    · rw [Term.mapLookup_mapPut, if_pos (Term.compareExact_self _)]; rfl

theorem Steps.reachable {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} :
    Steps A p s s' → Vrr.Reachable s → Vrr.Reachable s'
  | .refl, reach => reach
  | .step first _ rest, reach => Steps.reachable rest (.step reach ⟨p, .inl first⟩)

open Elixir.Vsr.Replica in
theorem route_dvc (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {r e : Term}
    {w lnv k : Nat} {cmds : List Term} (event : MsgAbs ids (ids p) e (.doViewChange w cmds lnv k q.val)) :
    «route/2» (disp (depth + 2)) e r = «do_view_change_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Le, q', -, at_⟩ := MsgAbs.dvc event
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons at_.struct
  unfold «route/2»
  simp only [at_.struct]

/-- A step on DO-VIEW-CHANGE `w, log, lnv, k` from `q` refines the model from
every reachable system holding that message, given the model's invariant
`OwnDvc`. -/
theorem dvc_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {r e r' effs : Term} {w lnv k : Nat} {cmds L : List Term} {C : Term}
    (event : MsgAbs ids (ids p) e (.doViewChange w cmds lnv k q.val))
    (named : Named (disp (depth + 2)) ids p r) (base : Base r L L.length C) (effects : Bound "effects" r .nil)
    (own : ∀ s : Vrr.Sys c Term, Vrr.Reachable s → OwnDvc p s)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    ∀ s : Vrr.Sys c Term, Vrr.Reachable s → Abs r (s.procs p) → Mem ids p r s →
      .doViewChange w cmds lnv k q.val ∈ s.msgs →
      ∃ s', Steps A p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs (Vrr.committed (s'.procs p)) ∧ FixedKeys r r' ∧
        Bound "effects" r' .nil ∧ Bound "log_write" r' (.atom "nil") ∧ DiskStep r r' effs :=
  fun s reach abs mem sent => refines_at abs (by
    rw [route_dvc depth event]
    exact ((dvc_post depth event named base abs mem effects sent (fun s' steps => own s' (steps.reachable reach))
      (fun s' steps => steps.reachable reach) (G := False) False.elim).returns).mono fun _ h => h.1)
    stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
