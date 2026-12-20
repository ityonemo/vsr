module

public import Refine.Commit

@[expose] public section

/-! Steps that end handlers which install a log: the timer reset and the
PREPARE-OK to the primary (§5.3 step 3, §6.4, §7). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

theorem Named.keep {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {v v' : Term}
    {ks : List String} (named : Named d ids p v) (keeps : Keeps ks v v')
    (node : "node_id" ∉ ks := by decide) (replicas : "replicas" ∉ ks := by decide)
    (size : "cluster_size" ∉ ks := by decide) : Named d ids p v' := by
  obtain ⟨self, distinct, exact, size', R, bound, primary, members⟩ := named
  exact ⟨keeps _ node _ self, distinct, exact, keeps _ size _ size', R, keeps _ replicas _ bound, primary, members⟩

open Elixir.Vsr.Replica in
theorem reset_timer_post {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {v : Term} (post : PostAt A ids p r₀ s s' v) (named : Named d ids p v) :
    Yields (PostAt A ids p r₀ s s') («reset_primary_inactivity_timer/1» d v) := by
  obtain ⟨steps, abs, mem, fixed, L, effects, ok⟩ := post
  obtain ⟨E, rfl⟩ := abs.map
  rw [reset_timer_eq named abs effects, Yields_ok]
  exact ⟨steps, abs.put _, mem.put _, fixed.put _, _, Bound.put_same, ok.other (timerEffect_notSend _ _)⟩

open Elixir.Vsr.Replica in
/-- PREPARE-OK `v, n, p` to the primary, which a primary does not send itself. -/
theorem send_prepare_ok_post {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {v : Term} {n : Nat} (post : PostAt A ids p r₀ s s' v) (named : Named d ids p v)
    (op : Bound "op_number" v (.integer n))
    (mem : p ≠ Vrr.primary c (s'.procs p).viewNum → .prepareOk (s'.procs p).viewNum n p.val ∈ s'.msgs) :
    Yields (PostAt A ids p r₀ s s') («send_prepare_ok/1» d v) := by
  have abs := post.2.1
  obtain ⟨E, rfl⟩ := abs.map
  unfold «send_prepare_ok/1»
  rw [primary?_eq named abs, Except.ok_bind]
  by_cases pr : p = Vrr.primary c (s'.procs p).viewNum
  · have yes : decide (p = Vrr.primary c (s'.procs p).viewNum) = true := decide_eq_true pr
    have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
    simp only [yes, boolTerm, member, Except.guard_ok]
    split
    · rename_i h; simp at h
    · simpa using post
  · have no : decide (p = Vrr.primary c (s'.procs p).viewNum) = false := decide_eq_false pr
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, boolTerm, member, Except.guard_ok, primary_eq named abs, abs.view, op, named.self,
      Except.pure_eq_ok, Except.ok_bind]
    unfold «send_to/3»
    refine emit_send (M := .prepareOk (s'.procs p).viewNum n p.val) post ?_ (mem pr)
    refine Or.inr (Or.inl ⟨(s'.procs p).viewNum, n, p, ?_, ?_, ?_, ?_, rfl⟩) <;>
      simp [Bound, Term.getMapKeys_map, Term.mapLookup]

theorem Quiet.mono {ks ks' : List String} {v v' : Term} (quiet : Quiet ks v v') (sub : ∀ k ∈ ks, k ∈ ks') :
    Quiet ks' v v' := by
  refine ⟨fun k hk x h => quiet.1 k (fun mem => hk ?_) x h, quiet.2⟩
  rcases List.mem_cons.mp mem with rfl | mem
  · exact List.mem_cons_self
  · exact List.mem_cons_of_mem _ (sub k mem)

theorem Quiet.of_keeps {ks : List String} {v v' : Term} (keeps : Keeps ks v v') (effects : "effects" ∉ ks) :
    Quiet ks v v' :=
  ⟨fun k hk x h => keeps k (fun mem => hk (List.mem_cons_of_mem _ mem)) x h,
    fun L h => ⟨[], keeps _ effects _ h, by simp⟩⟩

/-- The keys installing a log changes after its first update. -/
def installKeys : List String := ["log", "log_write", "client_table", "commit_number", "inner"]

/-- The map `install_new_state/3` builds first. -/
def installMap (E : List (Term × Term)) (n view : Term) : List (Term × Term) :=
  Term.mapPut (.atom "last_normal_view") view (Term.mapPut (.atom "status") (.atom "normal")
    (Term.mapPut (.atom "op_number") n E))

open Elixir.Vsr.Replica in
/-- Installing the log `P ++ Ll`, numbered to `n`, and the commit-number `k`
(§7, §6.4) takes the model step `step` and sends its PREPARE-OK. -/
theorem install_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {E : List (Term × Term)} {L : List Term} {ns : Term} {P Ll pcmds cmds : List Term} {n k : Nat}
    (named : Named (disp (depth + 2)) ids p (.map E)) (abs : Abs (.map E) (s.procs p))
    (mem : Mem ids p (.map E) s) (effects : Bound "effects" (.map E) .nil) (base : Base (.map E) L L.length (.integer (s.procs p).commitNum))
    (opn : Bound "op_number" ns (.integer n)) (logged : Bound "log" ns (Term.list Ll))
    (committed : Bound "commit_number" ns (.integer k))
    (pre : LogAbs 1 P pcmds) (after : LogAbs (P.length + 1) Ll cmds) (length : P.length + Ll.length = n)
    (k_le : k ≤ n) (C_le : (s.procs p).commitNum ≤ P.length) (ps₁ : Vrr.ProcState Term)
    (hv : ps₁.viewNum = (s.procs p).viewNum) (hs : ps₁.status = .normal) (hl : ps₁.log = pcmds ++ cmds)
    (hlnv : ps₁.lastNormalView = (s.procs p).viewNum) (hd : ps₁.dvcSent = (s.procs p).dvcSent)
    (hc : ps₁.commitNum = max (s.procs p).commitNum k)
    (kept : pcmds.take (s.procs p).commitNum = (s.procs p).log.take (s.procs p).commitNum)
    (step : Vrr.Step p s ⟨Vrr.update s.procs p ps₁, s.msgs ++ [.prepareOk (s.procs p).viewNum n p.val]⟩)
    {G : Prop} (strict : G → (∀ x ∈ pcmds ++ cmds, CmdGood x) ∧ Begun (.map E)) :
    Ret G (Post A ids p (.map E) s) («install_new_state/3» (disp (depth + 2)) (.map E) ns (Term.list P)) := by
  unfold «install_new_state/3»
  simp only [opn, abs.view, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true]
  let ps := s.procs p
  let v₁ := Term.map (installMap E (.integer n) (.integer ps.viewNum))
  have hop := base.op
  have hst := abs.status
  have hlnv₀ := abs.lnv
  refine Ret.bind (Q := fun x => x = v₁) (Yields.ret ?_) fun _ same => ?_
  · iterate 2 (refine yields_update_then ?_ ?_; · refine Exists.intro ?_ ?_; rotate_left; puts)
    refine yields_update ?_ rfl
    refine Exists.intro ?_ ?_; rotate_left; puts
  subst same
  simp only [logged, append_lists, Except.ok_bind, Except.pure_eq_ok]
  let v₂ := Term.map (Term.mapPut (.atom "log_write") (.tuple #[.atom "replace", Term.list (P ++ Ll)])
    (Term.mapPut (.atom "log") (Term.list (P ++ Ll)) (installMap E (.integer n) (.integer ps.viewNum))))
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
  have base₁ : Base v₁ L n (.integer ps.commitNum) := by
    simp only [v₁, installMap]
    exact ((base.put_op n).put).put
  have base₂ : Base v₂ (P ++ Ll) n (.integer ps.commitNum) := (base₁.put_log _).put
  have quiet₂ : Quiet installKeys v₁ v₂ :=
    (Quiet.put (by simp [installKeys])).trans (Quiet.put (by simp [installKeys]))
  obtain ⟨T, Lt, tb, -, okT⟩ := abs.table
  have tb₂ : Bound "client_table" v₂ (.map T) := by
    simp only [v₂, installMap]
    repeat (refine Bound.put ?_ (by decide))
    exact tb
  have keyed : ∀ e ∈ P ++ Ll, Keyed e := fun e he => by
    rcases List.mem_append.mp he with h | h
    · exact pre.keyed e h
    · exact after.keyed e h
  have logAbs : LogAbs 1 (P ++ Ll) (pcmds ++ cmds) := LogAbs.append pre (by simpa [Nat.add_comm] using after)
  have prefixC : (pcmds ++ cmds).take ps.commitNum = Vrr.committed ps := by
    have : ps.commitNum ≤ pcmds.length := by rw [← pre.length]; exact C_le
    rw [List.take_append_of_le_length this]; exact kept
  have exec₂ : ExecOk v₂ ((pcmds ++ cmds).take ps.commitNum) := by
    rw [prefixC]
    simp only [v₂, installMap]
    iterate 5 refine ExecOk.put ?_
    exact abs.exec
  have view₁ : Bound "view_number" v₁ (.integer ps.viewNum) := by
    simp only [v₁, installMap]; exact ((abs.view.put (by decide)).put (by decide)).put (by decide)
  have status₁ : Bound "status" v₁ (statusTerm .normal) := by
    simp only [v₁, installMap, statusTerm]; exact Bound.put_same.put (by decide)
  have lnv₁ : Bound "last_normal_view" v₁ (.integer ps.viewNum) := by
    simp only [v₁, installMap]; exact Bound.put_same
  have effects₁ : Bound "effects" v₁ (Term.list []) := by
    simp only [v₁, installMap]; exact ((effects.put (by decide)).put (by decide)).put (by decide)
  have named₁ : Named (disp (depth + 2)) ids p v₁ := by
    simp only [v₁, installMap]
    iterate 3 refine Named.put _ ?_
    exact named
  have dvc₁ : Bound "do_view_change_sent" v₁ (boolTerm ps.dvcSent) := by
    simp only [v₁, installMap]; exact ((abs.dvc.put (by decide)).put (by decide)).put (by decide)
  refine Ret.bind (Yields.ret ((rebuild_table (depth + 2) base₂ tb₂ okT.shape keyed).and_returns
    (rebuild_keeps (depth + 2) base₂ (by omega)))) fun v₃ ⟨⟨T₃, tb₃, ok₃, from₃⟩, base₃, keeps₃⟩ => ?_
  have exec₃ : ExecOk v₃ ((pcmds ++ cmds).take ps.commitNum) :=
    exec₂.transfer (fun I h => keeps₃ _ (by decide) _ h) tb₂ tb₃ from₃
  have quiet₃ : Quiet installKeys v₁ v₃ :=
    quiet₂.trans ((Quiet.of_keeps keeps₃ (by decide)).mono (by simp [installKeys]))
  obtain ⟨E₃, rfl⟩ := base₃.map
  have kept₃ : ∀ key x, key ≠ "client_table" → key ≠ "log" → key ≠ "log_write" →
      Bound key (Term.map (installMap E (.integer n) (.integer ps.viewNum))) x → Bound key (.map E₃) x :=
    fun key x h1 h2 h3 h =>
      keeps₃ _ (by simp [h1]) _ ((h.put (by simpa using h2.symm)).put (by simpa using h3.symm))
  simp only [base₃.commit, committed, Except.pure_eq_ok, Except.ok_bind]
  let R : Term → Term → Prop := fun client m => Answers client m (Vrr.committed ps₁)
  have committed₁ : Vrr.committed ps₁ = (pcmds ++ cmds).take (max ps.commitNum k) := by
    simp only [Vrr.committed, hl, hc]; rfl
  refine Ret.bind (Q := fun v => Base v (P ++ Ll) n (.integer ↑(max ps.commitNum k)) ∧
      Loud R committedKeys (.map E₃) v ∧
      (∃ T', Bound "client_table" v (.map T') ∧ TableOk T' (P ++ Ll)) ∧ ExecOk v (Vrr.committed ps₁)) ?_
    fun v₄ ⟨base₄, quiet₄, ⟨T₄, tb₄, ok₄⟩, exec₄⟩ => ?_
  · unfold «apply_commit_number/2»
    simp only [base₃.commit, base₃.op, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«=</2_integers»,
      Erlang.erlang.«>/2_integers»]
    by_cases small : (k : Int) ≤ ps.commitNum
    · have : max ps.commitNum k = ps.commitNum := by omega
      simp only [small, ↓reduceIte, Term.true, Ret_ok, this]
      rw [committed₁, this]
      exact ⟨base₃, (Quiet.refl _ _).loud _, ⟨T₃, tb₃, ok₃⟩, exec₃⟩
    · have big : ¬ (n : Int) < k := by omega
      have le : (k : Int) ≤ n := by omega
      have : max ps.commitNum k = k := by omega
      simp only [small, big, le, ↓reduceIte, Term.false, Term.true, this]
      simp only [R]
      rw [committed₁]
      have hn : (P ++ Ll).length = n := by simp; omega
      refine (apply_committed2_exec depth base₃ logAbs tb₃ ok₃ exec₃ k (by omega) (strict := fun g =>
        StrictCommit.of (named₁.keep (ks := ["client_table", "log", "log_write"])
          (fun key hk x h => kept₃ key x (by simp_all) (by simp_all) (by simp_all) h))
          (kept₃ _ _ (by decide) (by decide) (by decide) view₁) (kept₃ _ _ (by decide) (by decide) (by decide) status₁)
          (by decide) (strict g).1)).mono
        fun v ⟨b, l, t, e⟩ => ?_
      simp only [show max ps.commitNum k = k by omega, show max (ps.commitNum : Int) (k : Int) = k by omega]
        at b l e ⊢
      exact ⟨b, l, t, e⟩
  have quiet : Loud R installKeys v₁ v₄ :=
    (quiet₃.loud R).trans (quiet₄.mono fun key h => by
      simp only [committedKeys, installKeys, List.mem_cons, List.not_mem_nil, or_false] at h ⊢
      rcases h with h | h | h <;> simp [h])
  have keep : ∀ k x, k ∉ "effects" :: installKeys → Bound k v₁ x → Bound k v₄ x :=
    fun k x hk h => quiet.1 k hk x h
  have abs₄ : Abs v₄ ps₁ :=
    ⟨hv ▸ keep _ _ (by simp [installKeys]) view₁, hs ▸ keep _ _ (by simp [installKeys]) status₁, by simp [hs],
      ⟨P ++ Ll, base₄.log, hl ▸ logAbs⟩, hc ▸ base₄.commit,
      hlnv ▸ keep _ _ (by simp [installKeys]) lnv₁, hd ▸ keep _ _ (by simp [installKeys]) dvc₁,
      hl ▸ op_bound base₄.op logAbs (by simp; omega),
      ⟨T₄, _, tb₄, base₄.log, ok₄⟩, exec₄⟩
  have named₄ : Named (disp (depth + 2)) ids p v₄ := named₁.keep quiet.1 (by simp [installKeys])
    (by simp [installKeys]) (by simp [installKeys])
  let s₁ : Vrr.Sys c Term := ⟨Vrr.update s.procs p ps₁, s.msgs ++ [.prepareOk ps.viewNum n p.val]⟩
  have same : s₁.procs p = ps₁ := by simp [s₁, Vrr.update]
  have mem₁ : Mem ids p v₁ s := by
    simp only [v₁, installMap]; exact ((mem.put _).put _).put _
  have mem₄ : Mem ids p v₄ s₁ := (mem₁.keep quiet.1 (by simp [memKeys, installKeys])).mono
    (by rw [same, hv]) fun _ h => List.mem_append_left _ h
  obtain ⟨X, effects₄, quietX⟩ := quiet.2 [] effects₁
  simp only [List.append_nil] at effects₄
  have fixed₁ : Fixed (.map E) v₁ := by
    simp only [v₁, installMap]
    iterate 3 refine Fixed.put _ ?_
    exact Fixed.refl _
  have post₄ : PostAt A ids p (.map E) s s₁ v₄ :=
    ⟨Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), by rw [same]; exact abs₄, mem₄, ((Fixed.replace (P ++ Ll) fixed₁.1).keep keeps₃).keep quiet₄.1, X,
      effects₄, by rw [same]; simpa using (SendsOk.nil ids s₁.msgs _).loud quietX⟩
  obtain ⟨E₄, rfl⟩ := base₄.map
  rw [reset_timer_eq named₄ abs₄ effects₄, Except.ok_bind]
  have post₅ := post₄
  obtain ⟨steps, -, mem₅, fixed₅, L₅, effects₅, ok⟩ := post₅
  have hX : L₅ = X := list_inj (bound_unique effects₅ effects₄)
  subst hX
  refine Yields.ret <| (send_prepare_ok_post (s' := s₁) ⟨steps, by rw [same]; exact abs₄.put _, mem₅.put _, fixed₅.put _, _, Bound.put_same,
    ok.other (timerEffect_notSend _ _)⟩ (named₄.put _)
    (base₄.op.put (by decide)) fun _ => by rw [same, hv]; simp [s₁, ps]).mono fun _ h => h.post

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
