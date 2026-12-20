module

public import Refine.PrepareOk
public import Vrr.Safety

@[expose] public section

/-! A step on START-VIEW refines the model's `acceptStartView` (§6.4). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

/-- The event START-VIEW `w, log, k`. Its commit-number is within its log, as
in every START-VIEW the model sends. -/
structure StartViewEvent (e : Term) (w : Nat) (L cmds : List Term) (k : Nat) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.StartView")
  view : Bound "view" e (.integer w)
  log : Bound "log" e (Term.list L)
  entries : LogAbs 1 L cmds
  commit : Bound "commit_number" e (.integer k)

/-- The replica's map as START-VIEW sets its view, status and op-number, and
forgets what it remembered of the old view. -/
def startMap (E : List (Term × Term)) (w n : Term) : List (Term × Term) :=
  Term.mapPut (.atom "do_view_changes") (.map []) (Term.mapPut (.atom "start_view_changes") .nil
    (Term.mapPut (.atom "prepare_oks") (.map []) (Term.mapPut (.atom "op_number") n
      (Term.mapPut (.atom "last_normal_view") w (Term.mapPut (.atom "status") (.atom "normal")
        (Term.mapPut (.atom "view_number") w E))))))

/-- What a backup did on START-VIEW `w` with a log of `n` commands (§6.4): it
is in `w`, in status normal, with op-number `n`, and has sent PREPARE-OK for
`n` to the primary when it was `behind`. -/
def InstallDid (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (w n : Nat) (behind : Prop) (v : Term) : Prop :=
  Bound "view_number" v (.integer w) ∧ Bound "status" v (statusTerm .normal) ∧
    Bound "op_number" v (.integer n) ∧
    (behind → ∃ m, MsgAbs ids (ids (Vrr.primary c w)) m (.prepareOk w n p.val) ∧
      Has (sendTerm (ids (Vrr.primary c w)) m) v)

open Elixir.Vsr.Replica in
theorem start_view_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r e : Term} {w k : Nat} {Ll cmds L : List Term}
    (event : StartViewEvent e w Ll cmds k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer (s.procs p).commitNum))
    (abs : Abs r (s.procs p)) (mem : Mem ids p r s) (effects : Bound "effects" r .nil)
    (sent : .startView w cmds k ∈ s.msgs) (k_le : k ≤ cmds.length)
    (C_le : (s.procs p).commitNum ≤ (s.procs p).log.length)
    (mono : ∀ s', Vrr.Step p s s' → Vrr.committed (s.procs p) <+: Vrr.committed (s'.procs p)) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s ∧ Begun r) :
    Ret G (fun v => Post A ids p r s v ∧ (Vrr.primary c w ≠ p → ((s.procs p).viewNum < w ∨
      ((s.procs p).viewNum = w ∧ (s.procs p).status = .viewChange)) →
      InstallDid ids p w cmds.length (max (s.procs p).commitNum k < cmds.length) v))
      («start_view_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «start_view_impl/2»
  simp only [event.struct, event.view, event.log, named.primary_for_view, named.self, ne_ids named, abs.view,
    abs.status, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«>/2_integers», Erlang.erlang.«==/2_integers»,
    statusTerm_viewChange, status_eq]
  have live := abs.live
  let ps := s.procs p
  -- §6.4: from another replica, for a later view, or the current one in view change.
  let acc : Prop := Vrr.primary c w ≠ p ∧ (ps.viewNum < w ∨ (ps.viewNum = w ∧ ps.status = .viewChange))
  have cond : ∀ b₁ b₂ b₃ : Bool, Except.andAlso (Except.ok (boolTerm (decide (Vrr.primary c w ≠ p))))
      (Except.orElse (Except.ok (if ((s.procs p).viewNum : Int) < w then Term.true else Term.false))
        (Except.andAlso (Except.ok (if (w : Int) = (s.procs p).viewNum then Term.true else Term.false))
          (Except.ok (if (s.procs p).status = Vrr.Status.viewChange then Term.true else Term.false)) b₃) b₂) b₁ =
      .ok (boolTerm (decide acc)) := by
    intro b₁ b₂ b₃
    simp only [acc, ps]
    by_cases h1 : Vrr.primary c w = p <;> by_cases h2 : (s.procs p).viewNum < w <;>
      by_cases h3 : (s.procs p).viewNum = w <;> by_cases h4 : (s.procs p).status = .viewChange <;>
      simp [h1, h2, h3, h4, boolTerm, Except.orElse, Term.true, Term.false] <;> omega
  rw [cond]
  by_cases accepted : acc
  case neg =>
    simp only [decide_eq_false accepted, boolTerm, Except.ok_bind, Except.pure_eq_ok, Ret_ok]
    exact ⟨⟨s, PostAt.start abs mem effects⟩, fun h1 h2 => absurd ⟨h1, h2⟩ accepted⟩
  simp only [decide_eq_true accepted, boolTerm, Except.ok_bind, Erlang.erlang.«length/1_list»,
    Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have hll := event.entries.length
  let v₁ := Term.map (startMap E (.integer w) (.integer Ll.length))
  have hview := abs.view
  have hst := abs.status
  have hlnv := abs.lnv
  have hop := base.op
  obtain ⟨Os, hoks, -⟩ := mem.oks
  obtain ⟨Qs, hsvcs, -⟩ := mem.svcs
  obtain ⟨Ds, hdvcs, -⟩ := mem.dvcs
  refine Ret.bind (Q := fun x => x = v₁) (Yields.ret ?_) fun _ same => ?_
  · iterate 6 (refine yields_update_then ?_ ?_; · refine Exists.intro ?_ ?_; rotate_left; puts)
    refine yields_update ?_ rfl
    refine Exists.intro ?_ ?_; rotate_left; puts
  subst same
  let v₂ := Term.map (Term.mapPut (.atom "log_write") (.tuple #[.atom "replace", Term.list Ll])
    (Term.mapPut (.atom "log") (Term.list Ll) (startMap E (.integer w) (.integer Ll.length))))
  refine Ret.bind (Q := fun x => x = v₂) (Ret.intro ?_ fun g => ?_) fun _ same => ?_
  · unfold «replace_log/2»
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    refine update_then ?_
    exact update_returns rfl
  · have hw := (strict g).2.2
    have hlog := base.log
    unfold «replace_log/2»
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    refine yields_update_then ?_ (yields_update ?_ rfl)
    · refine Exists.intro ?_ ?_; rotate_left; puts
    · refine Exists.intro ?_ ?_; rotate_left; puts
  subst same
  have base₁ : Base v₁ L Ll.length (.integer ps.commitNum) := by
    simp only [v₁, startMap]
    exact ((((((base.put).put).put).put_op _).put).put_votes []).put_dvcs []
  have base₂ : Base v₂ Ll Ll.length (.integer ps.commitNum) := (base₁.put_log _).put
  have quiet₂ : Quiet installKeys v₁ v₂ :=
    (Quiet.put (by simp [installKeys])).trans (Quiet.put (by simp [installKeys]))
  obtain ⟨T, Lt, tb, lb, okT⟩ := abs.table
  have tb₂ : Bound "client_table" v₂ (.map T) := by
    simp only [v₂, startMap]
    repeat (refine Bound.put ?_ (by decide))
    exact tb
  let ps₁ : Vrr.ProcState Term :=
    { ps with
      log := cmds
      viewNum := w
      status := .normal
      lastNormalView := w
      commitNum := max ps.commitNum k }
  let s₁ : Vrr.Sys c Term := ⟨Vrr.update s.procs p ps₁,
    s.msgs ++ (if k < cmds.length then [.prepareOk w cmds.length p.val] else [])⟩
  have step : Vrr.Step p s s₁ :=
    Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
      Or.inl ⟨live, w, cmds, k, sent, accepted.1, accepted.2, rfl, rfl⟩
  have same : s₁.procs p = ps₁ := by simp [s₁, Vrr.update]
  -- The new log keeps the committed prefix (M2), so the state machine agrees with it.
  have pre₁ : Vrr.committed ps <+: cmds.take (max ps.commitNum k) := by
    have := mono s₁ step; rwa [same] at this
  have keptC : cmds.take ps.commitNum = Vrr.committed ps := by
    have lenC : (Vrr.committed ps).length = ps.commitNum := by
      simp only [Vrr.committed, List.length_take]; exact Nat.min_eq_left C_le
    have h := List.prefix_iff_eq_take.mp pre₁
    rw [lenC, List.take_take] at h
    rw [h]; congr 1; omega
  have exec₂ : ExecOk v₂ (cmds.take ps.commitNum) := by
    rw [keptC]
    simp only [v₂, startMap]
    iterate 9 refine ExecOk.put ?_
    exact abs.exec
  have view₁ : Bound "view_number" v₁ (.integer w) := by
    simp only [v₁, startMap]; iterate 6 refine Bound.put ?_ (by decide)
    exact Bound.put_same
  have status₁ : Bound "status" v₁ (statusTerm .normal) := by
    simp only [v₁, startMap, statusTerm]; iterate 5 refine Bound.put ?_ (by decide)
    exact Bound.put_same
  have effects₁ : Bound "effects" v₁ (Term.list []) := by
    simp only [v₁, startMap]; iterate 7 refine Bound.put ?_ (by decide)
    exact effects
  have lnv₁ : Bound "last_normal_view" v₁ (.integer w) := by
    simp only [v₁, startMap]; iterate 4 refine Bound.put ?_ (by decide)
    exact Bound.put_same
  have dvc₁ : Bound "do_view_change_sent" v₁ (boolTerm ps.dvcSent) := by
    simp only [v₁, startMap]; iterate 7 refine Bound.put ?_ (by decide)
    exact abs.dvc
  have named₁ : Named (disp (depth + 2)) ids p v₁ := by
    simp only [v₁, startMap]
    iterate 7 refine Named.put _ ?_
    exact named
  refine Ret.bind (Yields.ret ((rebuild_table (depth + 2) base₂ tb₂ (TableOk.shape okT)
    (LogAbs.keyed event.entries)).and_returns (rebuild_keeps (depth + 2) base₂ (by omega))))
    fun v₃ ⟨⟨T₃, tb₃, ok₃, from₃⟩, base₃, keeps₃⟩ => ?_
  have exec₃ : ExecOk v₃ (cmds.take ps.commitNum) :=
    exec₂.transfer (fun I h => keeps₃ _ (by decide) _ h) tb₂ tb₃ from₃
  have quiet₃ : Quiet installKeys v₁ v₃ :=
    quiet₂.trans ((Quiet.of_keeps keeps₃ (by decide)).mono (by simp [installKeys]))
  obtain ⟨E₃, rfl⟩ := base₃.map
  simp only [event.commit, Except.pure_eq_ok, Except.ok_bind]
  let R : Term → Term → Prop := fun client m => Answers client m (Vrr.committed ps₁)
  have kept₃ : ∀ key x, key ≠ "client_table" → key ≠ "log" → key ≠ "log_write" →
      Bound key (Term.map (startMap E (.integer w) (.integer Ll.length))) x → Bound key (.map E₃) x :=
    fun key x h1 h2 h3 h =>
      keeps₃ _ (by simp [h1]) _ ((h.put (by simpa using h2.symm)).put (by simpa using h3.symm))
  refine Ret.bind (apply_committed2_exec depth base₃ event.entries tb₃ ok₃ exec₃ k (by omega)
    (strict := fun g => StrictCommit.of (named₁.keep (ks := ["client_table", "log", "log_write"])
      (fun key hk x h => kept₃ key x (by simp_all) (by simp_all) (by simp_all) h))
      (kept₃ _ _ (by decide) (by decide) (by decide) view₁) (kept₃ _ _ (by decide) (by decide) (by decide) status₁)
      (by decide) fun x hx => (strict g).1.msg sent x (by simpa [Vrr.Msg.cmds] using hx)))
    fun v₄ ⟨base₄, quiet₄, ⟨T₄, tb₄, ok₄⟩, exec₄⟩ => ?_
  replace quiet₄ : Loud R committedKeys (.map E₃) v₄ := quiet₄
  replace exec₄ : ExecOk v₄ (Vrr.committed ps₁) := exec₄
  have quiet : Loud R installKeys v₁ v₄ :=
    (quiet₃.loud R).trans (quiet₄.mono fun key h => by
      simp only [committedKeys, installKeys, List.mem_cons, List.not_mem_nil, or_false] at h ⊢
      rcases h with h | h | h <;> simp [h])
  have keep : ∀ key x, key ∉ "effects" :: installKeys → Bound key v₁ x → Bound key v₄ x :=
    fun key x hk h => quiet.1 key hk x h
  have abs₄ : Abs v₄ ps₁ :=
    ⟨keep _ _ (by simp [installKeys]) view₁, keep _ _ (by simp [installKeys]) status₁, by simp [ps₁],
      ⟨Ll, base₄.log, event.entries⟩,
      by rw [show ((max ps.commitNum k : Nat) : Int) = max (ps.commitNum : Int) k by omega]; exact base₄.commit, keep _ _ (by simp [installKeys]) lnv₁,
      keep _ _ (by simp [installKeys]) dvc₁, op_bound base₄.op event.entries rfl, ⟨T₄, _, tb₄, base₄.log, ok₄⟩,
      exec₄⟩
  have named₄ : Named (disp (depth + 2)) ids p v₄ := named₁.keep quiet.1 (by simp [installKeys])
    (by simp [installKeys]) (by simp [installKeys])
  have mem₄ : Mem ids p v₄ s₁ := by
    refine Mem.empty s₁ (keep _ _ (by simp [installKeys]) ?_) (keep _ _ (by simp [installKeys]) ?_)
      (keep _ _ (by simp [installKeys]) ?_)
    · simp only [v₁, startMap]; refine Bound.put ?_ (by decide); exact Bound.put_same
    · simp only [v₁, startMap]; iterate 2 refine Bound.put ?_ (by decide)
      exact Bound.put_same
    · simp only [v₁, startMap]; exact Bound.put_same
  obtain ⟨X, effects₄, quietX⟩ := quiet.2 [] effects₁
  simp only [List.append_nil] at effects₄
  have fixed₁ : Fixed (.map E) v₁ := by
    simp only [v₁, startMap]
    iterate 7 refine Fixed.put _ ?_
    exact Fixed.refl _
  have fixed₄ : Fixed (.map E) v₄ := ((Fixed.replace Ll fixed₁.1).keep keeps₃).keep quiet₄.1
  have post₄ : PostAt A ids p (.map E) s s₁ v₄ :=
    ⟨Steps.one step (by intro _ _ _ _ h; simp only [s₁, List.append_cancel_left_eq] at h; split at h <;> simp at h), by rw [same]; exact abs₄, mem₄, fixed₄, X, effects₄,
      by rw [same]; simpa using (SendsOk.nil ids s₁.msgs _).loud quietX⟩
  obtain ⟨E₄, rfl⟩ := base₄.map
  rw [reset_timer_eq named₄ abs₄ effects₄]
  have commit₅ : Bound "commit_number" (.map (Term.mapPut (.atom "effects") (Term.list (timerEffect p ps₁ :: X)) E₄))
      (.integer (max (ps.commitNum : Int) k)) := base₄.commit.put (by decide)
  have op₅ : Bound "op_number" (.map (Term.mapPut (.atom "effects") (Term.list (timerEffect p ps₁ :: X)) E₄))
      (.integer Ll.length) := base₄.op.put (by decide)
  simp only [Except.ok_bind, commit₅, op₅, Except.pure_eq_ok, Erlang.erlang.«</2_integers»]
  have sends₄ : SendsOk ids X s₁.msgs (Vrr.committed (s₁.procs p)) := by
    rw [same]; simpa using (SendsOk.nil ids s₁.msgs _).loud quietX
  have post₅ : PostAt A ids p (.map E) s s₁ (.map (Term.mapPut (.atom "effects") (Term.list (timerEffect p ps₁ :: X)) E₄)) :=
    ⟨Steps.one step (by intro _ _ _ _ h; simp only [s₁, List.append_cancel_left_eq] at h; split at h <;> simp at h), by rw [same]; exact abs₄.put _, mem₄.put _, fixed₄.put _, _, Bound.put_same,
      sends₄.other (timerEffect_notSend _ _)⟩
  by_cases behind : max ps.commitNum k < Ll.length
  · have : max (ps.commitNum : Int) k < Ll.length := by omega
    simp only [this, ↓reduceIte, Term.true]
    have op₆ : Bound "op_number" (.map (Term.mapPut (.atom "effects") (Term.list (timerEffect p ps₁ :: X)) E₄))
        (.integer cmds.length) := hll ▸ op₅
    refine Yields.ret <| ((send_prepare_ok_post post₅ (named₄.put _) (base₄.op.put (by decide)) fun _ => ?_).and_returns
      (send_prepare_ok_did (named₄.put _) (abs₄.put _) op₆ (base₄.put_effects _))).mono
      fun _ ⟨h, _, keeps, _, has⟩ => ⟨h.post, fun pr _ => ⟨keeps _ (by decide) _ (abs₄.put _).view,
        keeps _ (by decide) _ (abs₄.put _).status, keeps _ (by decide) _ op₆, fun _ => has (Ne.symm pr)⟩⟩
    have lt : k < cmds.length := by omega
    rw [same]
    simp [s₁, ps₁, lt, hll]
  · have : ¬ max (ps.commitNum : Int) k < Ll.length := by omega
    simp only [this, ↓reduceIte, Term.false, Ret_ok]
    exact ⟨⟨s₁, post₅⟩, fun _ _ => ⟨(abs₄.put _).view, (abs₄.put _).status, hll ▸ op₅,
      fun h => absurd (by rw [hll]; exact h) behind⟩⟩

open Elixir.Vsr.Replica in
theorem route_start_view (depth : Nat) {r e : Term} {w k : Nat} {Ll cmds : List Term}
    (event : StartViewEvent e w Ll cmds k) :
    «route/2» (disp (depth + 2)) e r = «start_view_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on START-VIEW `w, log, k` refines the model, given that message is
on the network. -/
theorem start_view_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs : Term} {w k : Nat} {Ll cmds L : List Term} {C : Nat}
    (event : StartViewEvent e w Ll cmds k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (effects : Bound "effects" r .nil) (k_le : k ≤ cmds.length)
    (C_le : C ≤ L.length)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    ∀ s : Vrr.Sys c Term, Vrr.Reachable s → Abs r (s.procs p) → Mem ids p r s →
      .startView w cmds k ∈ s.msgs →
      ∃ s', Steps A p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs (Vrr.committed (s'.procs p)) ∧
        FixedKeys r r' ∧ Bound "effects" r' .nil ∧ Bound "log_write" r' (.atom "nil") ∧ DiskStep r r' effs :=
  fun s reach abs mem sent => refines_at abs (by
    have hC : C = (s.procs p).commitNum := by
      have := bound_unique base.commit abs.commit
      simp only [Term.integer.injEq] at this; omega
    subst hC
    obtain ⟨L', log', logAbs⟩ := abs.log
    have hL := list_inj (bound_unique base.log log')
    subst hL
    rw [route_start_view depth event]
    exact (start_view_post depth event named base abs mem effects sent k_le (by rw [← logAbs.length]; exact C_le)
      (fun s' st => (Vrr.monotone reach ⟨p, .inl st⟩ p).2.2) (G := False) False.elim).returns.mono
      fun _ h => h.1) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
