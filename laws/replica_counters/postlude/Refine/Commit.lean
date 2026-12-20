module

public import Refine.Exec

@[expose] public section

/-! COMMIT refines the model: `acceptCommit`, `requestState`, `laterView`, or nothing. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

open Elixir.Vsr.Laws.ReplicaCountersTest

/-- What `normal_message_view/2` decides for a message of view `v`. -/
def nmv (ps : Vrr.ProcState Term) (v : Nat) : Term :=
  if ps.status ≠ .normal then .atom "drop"
  else if v < ps.viewNum then .atom "drop"
  else if ps.viewNum < v then .atom "later"
  else .atom "current"

open Elixir.Vsr.Replica in
theorem normal_message_view_eq {r : Term} {ps : Vrr.ProcState Term} (abs : Abs r ps) (v : Nat) :
    «normal_message_view/2» (.integer v) r = .ok (nmv ps v) := by
  unfold «normal_message_view/2»
  simp only [abs.status, abs.view, Except.pure_eq_ok, Except.ok_bind]
  have live := abs.live
  cases h : ps.status <;> simp_all [statusTerm, nmv, Erlang.erlang.«/=/2»]
  by_cases a : v < ps.viewNum
  · simp [a]
  · by_cases b : ps.viewNum < v
    · simp [a, b]
    · have : v = ps.viewNum := by omega
      simp [a, b, this]

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

open Elixir.Vsr.Replica in
theorem primary?_eq {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {ps : Vrr.ProcState Term} (named : Named d ids p r) (abs : Abs r ps) :
    «primary?/1» d r = .ok (boolTerm (decide (p = Vrr.primary c ps.viewNum))) := by
  unfold «primary?/1» «primary/1»
  have live := abs.live
  have status := abs.status
  simp only [named.self, abs.view, Except.pure_eq_ok, Except.ok_bind]
  cases h : ps.status <;> rw [h] at status <;> simp_all [statusTerm, named.primary_for_view, named.distinct]

open Elixir.Vsr.Replica in
theorem primary?_ok {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term} {w : Nat}
    {st : Vrr.Status} (named : Named d ids p r) (view : Bound "view_number" r (.integer w))
    (status : Bound "status" r (statusTerm st)) (live : st ≠ .recovering) :
    ∃ x, «primary?/1» d r = .ok x := by
  unfold «primary?/1» «primary/1»
  simp only [named.self, view, Except.pure_eq_ok, Except.ok_bind]
  cases st <;> simp_all [statusTerm, named.primary_for_view, named.distinct]

/-- A replica in a state of the model, executing commands `Vsr.LawKv`
executes, raises nothing executing and replying. -/
theorem StrictCommit.of {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term} {w : Nat}
    {st : Vrr.Status} {cmds : List Term} (named : Named d ids p r) (view : Bound "view_number" r (.integer w))
    (status : Bound "status" r (statusTerm st)) (live : st ≠ .recovering) (good : ∀ cmd ∈ cmds, CmdGood cmd) :
    StrictCommit d r cmds Term.true :=
  ⟨good, primary?_ok named view status live, ⟨_, view⟩, .inl rfl⟩

/-- The timer effect of `reset_primary_inactivity_timer/1`. -/
def timerEffect (p : Vrr.Replica c) (ps : Vrr.ProcState Term) : Term :=
  if ps.status = .normal ∧ p = Vrr.primary c ps.viewNum then .atom "stop_primary_inactivity_timer"
  else .atom "restart_primary_inactivity_timer"

theorem timerEffect_notSend (p : Vrr.Replica c) (ps : Vrr.ProcState Term) : NotSend (timerEffect p ps) :=
  ⟨fun _ _ h => by unfold timerEffect at h; split at h <;> simp at h,
    fun _ _ h => by unfold timerEffect at h; split at h <;> simp at h,
    fun _ _ h => by unfold timerEffect at h; split at h <;> simp at h⟩

open Elixir.Vsr.Replica in
theorem reset_timer_eq {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {E : List (Term × Term)} {ps : Vrr.ProcState Term} {L : List Term}
    (named : Named d ids p (.map E)) (abs : Abs (.map E) ps) (effects : Bound "effects" (.map E) (Term.list L)) :
    «reset_primary_inactivity_timer/1» d (.map E) =
      .ok (.map (Term.mapPut (.atom "effects") (Term.list (timerEffect p ps :: L)) E)) := by
  unfold «reset_primary_inactivity_timer/1» «normal_primary?/1»
  have status := abs.status
  have live := abs.live
  simp only [status, primary?_eq named abs, Except.pure_eq_ok, Except.ok_bind]
  cases h : ps.status <;> by_cases pr : p = Vrr.primary c ps.viewNum <;>
    simp_all [statusTerm, boolTerm, timerEffect, emit_eq effects, Erlang.erlang.«==/2»]

open Elixir.Vsr.Replica in
/-- GET-STATE `w, n` from `p` to `q`, sent unless `q` is `p`. -/
theorem send_get_state_post {d : Dispatcher} {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {v : Term} {w n : Nat} (post : PostAt A ids p r₀ s s' v) (named : Named d ids p v)
    (view : Bound "view_number" v (.integer w)) (mem : q ≠ p → .getState w n p.val ∈ s'.msgs) :
    Yields (PostAt A ids p r₀ s s') («send_get_state/3» v (.integer n) (ids q)) := by
  obtain ⟨E, rfl⟩ := post.2.1.map
  unfold «send_get_state/3»
  simp only [named.self, named.exact, view, Except.pure_eq_ok, Except.ok_bind]
  by_cases same : q = p
  · subst same
    simp [boolTerm, post]
  · simp only [same, decide_false, boolTerm, Except.guard_ok]
    unfold «send_to/3»
    refine emit_send post ?_ (mem same)
    refine Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inr (Or.inl ⟨w, n, p, ?_, ?_, ?_, ?_, rfl⟩)))))) <;>
      simp [Bound, Term.getMapKeys_map, Term.mapLookup]

open Elixir.Vsr.Replica in
/-- On a backup, `apply_committed_operations/3` to a larger commit-number `n`
sets it, and changes nothing else but the state machine and the client
table. -/
theorem apply_committed_backup (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) (n : Int) (larger : C < n)
    (backup : «primary?/1» (disp (depth + 2)) v = .ok (.atom "false")) :
    Returns (fun v' => Base v' L O (.integer n) ∧ Keeps ["commit_number", "inner", "client_table"] v v')
      («apply_committed_operations/3» (disp (depth + 2)) v (.integer n) (.atom "true")) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «apply_committed_operations/3»
  dsimp only
  have commit := bound_iff.mp base.commit
  simp only [Erlang.erlang.«map_get/2», commit, Erlang.erlang.«=</2_integers», Except.ok_bind,
    Except.tryWith_ok, Except.pure_eq_ok]
  have small : ¬ n ≤ C := by omega
  · simp only [small, ↓reduceIte, Except.guard_ok, Term.false]
    simp only [base.log, base.commit, Except.pure_eq_ok, Except.ok_bind]
    tbind
    refine Returns.bind (Q := IsList) ?_ fun entries' listed => ?_
    · unfold «log_entries_range/3»
      simp only [Except.pure_eq_ok, Except.ok_bind]
      refine filter _ _ (fun x => ?_) L
      simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-log_entries_range/3-fun-0-/1».pure]
      unfold «-log_entries_range/3-fun-0-/3»
      read
      exact andAlso_total _ (by total) (by read_only; total)
    obtain ⟨l, rfl⟩ := listed
    read
    refine Returns.bind (map_reduce _ _ (fun x a => ?_) l _) fun r paired => ?_
    · simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-0-/2».pure]
      unfold «-apply_committed_operations/3-fun-0-/3»
      exact execute_total depth base x a
    obtain ⟨executed, inner, rfl⟩ := paired
    simp only [table, Except.pure_eq_ok, Except.ok_bind]
    refine Returns.bind (Q := IsMap) (reduce_list _ IsMap _ (fun x a holds => ?_) executed _ ⟨T, rfl⟩)
      fun t mapped => ?_
    · obtain ⟨A, rfl⟩ := holds
      simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-1-/2».pure]
      unfold «-apply_committed_operations/3-fun-1-/2»
      split
      · exact record_result_map A _ _
      · simp
    obtain ⟨T', rfl⟩ := mapped
    simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound base.commit, Except.ok_bind]
    rcases update_cases (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries) with
      updated | ⟨e, raised, ne⟩
    · have table' : Bound "client_table"
          (.map (Term.mapPut (.atom "inner") inner (Term.mapPut (.atom "commit_number") (.integer n) entries)))
          (.map T) := (table.put (by decide)).put (by decide)
      simp only [updated, Except.ok_bind, update_bound table', Except.andAlso, backup]
      have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
      simp only [member, Returns_ok]
      refine ⟨((base.put_commit _).put (by decide)).put_table T', fun k hk x h => ?_⟩
      simp only [List.mem_cons, List.not_mem_nil, or_false, not_or] at hk
      exact ((h.put (Ne.symm hk.1)).put (Ne.symm hk.2.1)).put (Ne.symm hk.2.2)
    · simp only [raised, Except.error_bind, Except.ok_bind, Returns_error]
      exact ne

/-- The model state a replica in state `ps` enters for view `w` (§6.1). -/
def entered (ps : Vrr.ProcState Term) (w : Nat) : Vrr.ProcState Term :=
  { ps with
    viewNum := w
    status := .viewChange
    lastNormalView := if ps.status = .normal then ps.viewNum else ps.lastNormalView
    dvcSent := false }

/-- The map `enter_view/2` builds before it resets the timer. -/
def enterMap (E : List (Term × Term)) (w lnv : Term) : List (Term × Term) :=
  Term.mapPut (.atom "do_view_change_sent") (.atom "false")
    (Term.mapPut (.atom "do_view_changes") (.map [])
      (Term.mapPut (.atom "start_view_changes") .nil
        (Term.mapPut (.atom "prepare_oks") (.map [])
          (Term.mapPut (.atom "last_normal_view") lnv
            (Term.mapPut (.atom "status") (.atom "view_change")
              (Term.mapPut (.atom "view_number") w E))))))

theorem enter_abs {E : List (Term × Term)} {ps : Vrr.ProcState Term} (abs : Abs (.map E) ps) (w : Nat) :
    Abs (.map (enterMap E (.integer w) (.integer ↑(entered ps w).lastNormalView))) (entered ps w) := by
  obtain ⟨L', log, logAbs⟩ := abs.log
  obtain ⟨T, Lt, table, logt, ok⟩ := abs.table
  have view := abs.view
  have commit := abs.commit
  have op := abs.op
  have exec : ExecOk (.map (enterMap E (.integer w) (.integer ↑(entered ps w).lastNormalView)))
      (Vrr.committed (entered ps w)) := by
    simp only [enterMap]
    iterate 7 refine ExecOk.put ?_
    exact abs.exec
  refine ⟨?_, ?_, by simp [entered], ⟨L', ?_, logAbs⟩, ?_, ?_, ?_, ?_, ⟨T, Lt, ?_, ?_, ok⟩, exec⟩ <;>
    simp only [enterMap, entered, statusTerm, boolTerm] <;> puts

theorem enter_named {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {E : List (Term × Term)}
    (named : Named d ids p (.map E)) (w lnv : Term) : Named d ids p (.map (enterMap E w lnv)) := by
  simp only [enterMap]
  iterate 7 refine Named.put _ ?_
  exact named

theorem enter_fixed {r₀ : Term} {E : List (Term × Term)} (fixed : Fixed r₀ (.map E)) (w lnv : Term) :
    Fixed r₀ (.map (enterMap E w lnv)) := by
  simp only [enterMap]
  iterate 7 refine Fixed.put _ ?_
  exact fixed

theorem enter_effects {E : List (Term × Term)} {L : List Term} (effects : Bound "effects" (.map E) (Term.list L))
    (w lnv : Term) : Bound "effects" (.map (enterMap E w lnv)) (Term.list L) := by
  simp only [enterMap]; puts

theorem enter_base {E : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (base : Base (.map E) L O C)
    (w lnv : Term) : Base (.map (enterMap E w lnv)) L O C := by
  simp only [enterMap]
  refine (((((((base.put (s := "view_number")).put (s := "status")).put (s := "last_normal_view")).put
    (s := "prepare_oks")).put_votes []).put_dvcs []).put (s := "do_view_change_sent"))

open Elixir.Vsr.Replica in
theorem enter_view_eq {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {E : List (Term × Term)} {ps : Vrr.ProcState Term} {L : List Term} {s : Vrr.Sys c Term}
    (named : Named d ids p (.map E)) (abs : Abs (.map E) ps) (effects : Bound "effects" (.map E) (Term.list L))
    (mem : Mem ids p (.map E) s) (w : Nat) :
    Yields (fun v' => ∃ lnv, v' = .map (Term.mapPut (.atom "effects")
        (Term.list (.atom "restart_primary_inactivity_timer" :: L))
        (enterMap E (.integer w) (.integer lnv))) ∧ lnv = (entered ps w).lastNormalView)
      («enter_view/2» d (.map E) (.integer w)) := by
  unfold «enter_view/2»
  have status := abs.status
  have live := abs.live
  simp only [status, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Yields.bind (Q := fun x => x = .integer ↑(entered ps w).lastNormalView) ?_ fun _ lnv => ?_
  · cases h : ps.status <;> simp_all [statusTerm, entered, abs.lnv, abs.view, Erlang.erlang.«==/2»]
  subst lnv
  refine Yields.bind (Q := fun x => x = .map (enterMap E (.integer w) (.integer ↑(entered ps w).lastNormalView)))
    ?_ fun _ same => ?_
  · have view := abs.view
    have status := abs.status
    have lnv := abs.lnv
    have dvc := abs.dvc
    obtain ⟨S, svcs, -⟩ := mem.svcs
    obtain ⟨O, oks, -⟩ := mem.oks
    obtain ⟨D, dvcs, -⟩ := mem.dvcs
    iterate 6 (refine yields_update_then ?_ ?_; · refine Exists.intro ?_ ?_; rotate_left; puts)
    refine yields_update ?_ rfl
    refine Exists.intro ?_ ?_; rotate_left; puts
  subst same
  have abs' := enter_abs abs w
  have named' := enter_named named (.integer w) (.integer ↑(entered ps w).lastNormalView)
  have effects' := enter_effects effects (.integer w) (.integer ↑(entered ps w).lastNormalView)
  rw [reset_timer_eq named' abs' effects', Yields_ok]
  exact ⟨_, by simp [timerEffect, entered], rfl⟩

/-- The event COMMIT `v, k`. -/
structure CommitEvent (e : Term) (v k : Nat) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.Commit")
  view : Bound "view" e (.integer v)
  commit : Bound "commit_number" e (.integer k)

theorem PostAt.start {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term} {r : Term}
    (abs : Abs r (s.procs p)) (mem : Mem ids p r s) (effects : Bound "effects" r .nil)
    (fixed : Fixed r₀ r := by exact Fixed.refl _) : PostAt A ids p r₀ s s r :=
  ⟨.refl, abs, mem, fixed, [], effects, SendsOk.nil _ _ _⟩

open Elixir.Vsr.Replica in
theorem primary_eq {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {ps : Vrr.ProcState Term} (named : Named d ids p r) (abs : Abs r ps) :
    «primary/1» d r = .ok (ids (Vrr.primary c ps.viewNum)) := by
  unfold «primary/1»
  have live := abs.live
  have status := abs.status
  simp only [abs.view, Except.pure_eq_ok, Except.ok_bind]
  cases h : ps.status <;> rw [h] at status <;> simp_all [statusTerm, named.primary_for_view]


open Elixir.Vsr.Replica in
/-- A normal replica that hears of a later view `v` moves to it and asks `q`
for its state (§5.1, §7 case 2). -/
theorem later_post (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {E : List (Term × Term)} {v : Nat} {M : Vrr.Msg Term} (named : Named (disp (depth + 2)) ids p (.map E))
    (abs : Abs (.map E) (s.procs p)) (mem : Mem ids p (.map E) s) (effects : Bound "effects" (.map E) .nil)
    (normal : (s.procs p).status = .normal) (later : (s.procs p).viewNum < v) (sent : M ∈ s.msgs)
    (hM : Vrr.normalMsgView M = some v) :
    Yields (Post A ids p (.map E) s) («start_state_transfer/3» (disp (depth + 2)) (.map E) (.integer v) (ids q)) := by
  have effects0 : Bound "effects" (.map E) (Term.list []) := effects
  unfold «start_state_transfer/3»
  refine Yields.bind (enter_view_eq named abs effects0 mem v) fun v₁ ⟨lnv, same, hlnv⟩ => ?_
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
  let s₁ : Vrr.Sys c Term :=
    ⟨Vrr.update s.procs p
      { s.procs p with
        viewNum := v
        status := .viewChange
        lastNormalView := (s.procs p).viewNum
        dvcSent := false },
      s.msgs ++ [.getState v (s.procs p).commitNum p.val]⟩
  have step : Vrr.Step p s s₁ :=
    Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
      Or.inl ⟨normal, M, v, sent, hM, later, rfl, rfl⟩
  have same : s₁.procs p = entered (s.procs p) v := by simp [s₁, Vrr.update, entered, normal]
  have post₁ : PostAt A ids p (.map E) s s₁ (.map (Term.mapPut (.atom "effects")
      (Term.list [.atom "restart_primary_inactivity_timer"])
      (enterMap E (.integer v) (.integer ↑(entered (s.procs p) v).lastNormalView)))) :=
    ⟨Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), by rw [same]; exact abs₁,
      Mem.empty _ (by simp only [enterMap]; puts) (by simp only [enterMap]; puts) (by simp only [enterMap]; puts),
      (enter_fixed (Fixed.refl _) _ _).put _, _, Bound.put_same,
      (SendsOk.nil _ _ _).other ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h, fun _ _ h => by simp at h⟩⟩
  refine (send_get_state_post (q := q) post₁ named₁ (abs₁.view : Bound _ _ (.integer ↑v)) fun _ => ?_).mono
    fun _ h => h.post
  simp [s₁, entered]

open Elixir.Vsr.Replica in
theorem commit_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {v k : Nat} {L : List Term} {C : Int}
    (event : CommitEvent e v k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (effects : Bound "effects" r .nil) (sent : .commit v k ∈ s.msgs) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s) :
    Ret G (Post A ids p r s) («commit_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «commit_impl/2»
  simp only [event.struct, event.view, event.commit, normal_message_view_eq abs, Except.pure_eq_ok,
    Except.ok_bind]
  have effects0 : Bound "effects" (.map E) (Term.list []) := effects
  unfold nmv
  by_cases normal : (s.procs p).status = .normal
  case neg =>
    simp only [normal, ne_eq, not_false_eq_true, ↓reduceIte]
    simp only [Ret_ok]
    exact ⟨s, PostAt.start abs mem effects⟩
  by_cases old : v < (s.procs p).viewNum
  · simp only [normal, old, ne_eq, not_true_eq_false, ↓reduceIte]
    simp only [Ret_ok]
    exact ⟨s, PostAt.start abs mem effects⟩
  by_cases later : (s.procs p).viewNum < v
  · simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, named.primary_for_view,
      Except.ok_bind]
    exact Yields.ret (later_post depth named abs mem effects normal later sent rfl)
  have current : v = (s.procs p).viewNum := by omega
  subst current
  simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, reset_timer_eq named abs effects0,
    Except.ok_bind]
  have abs_h := abs.put (k := "effects") (Term.list [timerEffect p (s.procs p)])
  have named_h := named.put (k := "effects") (Term.list [timerEffect p (s.procs p)])
  have base_h := base.put_effects [timerEffect p (s.procs p)]
  have effects_h : Bound "effects" (.map (Term.mapPut (.atom "effects")
      (Term.list [timerEffect p (s.procs p)]) E)) (Term.list [timerEffect p (s.procs p)]) := Bound.put_same
  have sends_h : SendsOk ids [timerEffect p (s.procs p)] s.msgs (Vrr.committed (s.procs p)) :=
    (SendsOk.nil _ _ _).other (timerEffect_notSend _ _)
  rw [primary?_eq named_h abs_h]
  by_cases pr : p = Vrr.primary c (s.procs p).viewNum
  · have yes : decide (p = Vrr.primary c (s.procs p).viewNum) = true := decide_eq_true pr
    have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
    simp only [yes, boolTerm, Except.ok_bind, member, Except.guard_ok]
    split
    · rename_i h; simp at h
    · simp only [Ret_ok]; exact ⟨s, .refl, abs_h, mem.put _, (Fixed.refl _).put _, _, effects_h, sends_h⟩
  · have no : decide (p = Vrr.primary c (s.procs p).viewNum) = false := decide_eq_false pr
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, boolTerm, Except.ok_bind, member, Except.guard_ok, Term.true]
    unfold «apply_commit_number/2»
    have hC : C = (s.procs p).commitNum := by
      have := bound_unique base.commit abs.commit; simpa using this
    simp only [abs_h.commit, base_h.op, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«=</2_integers»,
      Erlang.erlang.«>/2_integers»]
    by_cases small : (k : Int) ≤ (s.procs p).commitNum
    · simp only [small, ↓reduceIte, Term.true, Ret_ok]
      exact ⟨s, .refl, abs_h, mem.put _, (Fixed.refl _).put _, _, effects_h, sends_h⟩
    simp only [small, ↓reduceIte, Term.false]
    obtain ⟨L', log', logAbs⟩ := abs.log
    have hL : L = L' := list_inj (bound_unique base.log log')
    subst hL
    have hlen := logAbs.length
    by_cases big : (L.length : Int) < k
    · simp only [big, ↓reduceIte, Term.true]
      unfold «request_missing_operations/1»
      simp only [base_h.op, primary_eq named_h abs_h, Except.pure_eq_ok, Except.ok_bind]
      let s₁ : Vrr.Sys c Term :=
        ⟨s.procs, s.msgs ++ [.getState (s.procs p).viewNum (s.procs p).log.length p.val]⟩
      have step : Vrr.Step p s s₁ :=
        Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
          Or.inr <| Or.inl ⟨normal, rfl, rfl⟩
      have post₁ : PostAt A ids p (.map E) s s₁ _ :=
        ⟨Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), abs_h, (mem.put _).mono rfl fun M h => List.mem_append_left _ h, (Fixed.refl _).put _, _, effects_h,
          sends_h.mono fun M h => List.mem_append_left _ h⟩
      have n_eq : ((L.length : Int)) = (((s.procs p).log.length : Nat) : Int) := by rw [hlen]
      rw [n_eq]
      refine Yields.ret <| (send_get_state_post (q := Vrr.primary c (s.procs p).viewNum) post₁ named_h abs_h.view
        fun _ => ?_).mono fun _ h => h.post
      simp [s₁]
    simp only [big, ↓reduceIte, Term.false]
    have le : (k : Int) ≤ L.length := by omega
    simp only [le, ↓reduceIte, Term.true]
    unfold «apply_committed_operations/2»
    have notPrimary : «primary?/1» (disp (depth + 2))
        (.map (Term.mapPut (.atom "effects") (Term.list [timerEffect p (s.procs p)]) E)) = .ok (.atom "false") := by
      rw [primary?_eq named_h abs_h, no]; rfl
    obtain ⟨T₀, Lt, tb, lb, okT⟩ := abs_h.table
    have hLt : Lt = L := list_inj (bound_unique lb base_h.log)
    subst hLt
    have base_c : Base _ _ _ (.integer ((s.procs p).commitNum : Nat)) := hC ▸ base_h
    refine ((apply_committed_exec depth base_c logAbs tb okT abs_h.exec k (by omega) (.atom "true")
      (strict := fun g => StrictCommit.of named_h abs_h.view abs_h.status abs.live ((strict g).log p))).and_returns
      (apply_committed_backup depth base_h k (by omega) notPrimary)).mono
        fun v' ⟨⟨_, _, ⟨T', tb', ok'⟩, exec'⟩, base', keeps⟩ => ?_
    rw [show max (s.procs p).commitNum k = k by omega] at exec'
    let ps₁ : Vrr.ProcState Term := { s.procs p with commitNum := k }
    let s₁ : Vrr.Sys c Term := ⟨Vrr.update s.procs p ps₁, s.msgs⟩
    have step : Vrr.Step p s s₁ :=
      Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inl
        ⟨normal, fun h => pr h.symm, k, sent, by omega, by omega, rfl, rfl⟩
    have same : s₁.procs p = ps₁ := by simp [s₁, Vrr.update]
    have keep : ∀ k' x, k' ≠ "commit_number" ∧ k' ≠ "inner" ∧ k' ≠ "client_table" →
        Bound k' (.map (Term.mapPut (.atom "effects") (Term.list [timerEffect p (s.procs p)]) E)) x →
        Bound k' v' x := fun k' x ne h => keeps k' (by simp [ne.1, ne.2.1, ne.2.2]) x h
    refine ⟨s₁, Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), ?_, ((mem.put _).keep keeps).mono (by rw [same]) fun _ h => h,
      ((Fixed.refl _).put _).keep keeps, _, keep _ _ (by decide) effects_h,
      sends_h.mono (fun _ h => h) (by
        rw [same]
        exact (take_prefix _ (by omega) : (s.procs p).log.take (s.procs p).commitNum <+: (s.procs p).log.take k))⟩
    rw [same]
    obtain ⟨L₂, log₂, logAbs₂⟩ := abs_h.log
    exact ⟨keep _ _ (by decide) abs_h.view, keep _ _ (by decide) abs_h.status,
      abs.live, ⟨L₂, keep _ _ (by decide) log₂, logAbs₂⟩, base'.commit,
      keep _ _ (by decide) abs_h.lnv,
      keep _ _ (by decide) abs_h.dvc,
      keep _ _ (by decide) abs_h.op, ⟨T', _, tb', base'.log, ok'⟩, exec'⟩

open Elixir.Vsr.Replica in
theorem route_commit (depth : Nat) {r e : Term} {v k : Nat} (event : CommitEvent e v k) :
    «route/2» (disp (depth + 2)) e r = «commit_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on COMMIT `v, k` refines the model, given that message is on the
network. -/
theorem commit_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs : Term} {v k : Nat} {L : List Term} {C : Int}
    (event : CommitEvent e v k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (effects : Bound "effects" r .nil)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    Refines A ids p [.commit v k] r r' effs :=
  refines_of_route (fun s abs mem known => by
    rw [route_commit depth event]
    exact (commit_post depth event named base abs mem effects (known _ (by simp)) (G := False)
      False.elim).returns) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
