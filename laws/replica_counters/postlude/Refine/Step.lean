module

public import Refine.Abs

@[expose] public section

/-! `step/2` refines the model when the handler of its event does. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

open Elixir.Vsr.Laws.ReplicaCountersTest

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

theorem Abs.map {r : Term} {ps : Vrr.ProcState Term} (abs : Abs r ps) : ∃ E, r = .map E := by
  obtain ⟨E, rfl, -⟩ := Term.getMapKeys_eq_cons abs.view
  exact ⟨E, rfl⟩

/-- What a handler has done so far, from the system `s`: model steps of `p`
reach `s'`, where `p` is in a state of the replica `v`, and the network holds
every modelled message its effects send. -/
def PostAt (A : Term → Prop) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r₀ : Term) (s s' : Vrr.Sys c Term) (v : Term) :
    Prop :=
  Steps A p s s' ∧ Abs v (s'.procs p) ∧ Mem ids p v s' ∧ Fixed r₀ v ∧
    ∃ L, Bound "effects" v (Term.list L) ∧ SendsOk ids L s'.msgs (Vrr.committed (s'.procs p))

/-- What a handler leaves: `PostAt` some system. -/
def Post (A : Term → Prop) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r₀ : Term) (s : Vrr.Sys c Term) (v : Term) :
    Prop :=
  ∃ s', PostAt A ids p r₀ s s' v

theorem PostAt.post {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v : Term}
    (post : PostAt A ids p r₀ s s' v) : Post A ids p r₀ s v := ⟨s', post⟩

/-- A replica as a step begins: a log, and no log write pending. -/
def Begun (r₀ : Term) : Prop := (∃ L₀, Bound "log" r₀ (Term.list L₀)) ∧ Bound "log_write" r₀ (.atom "nil")

/-- A handler's replica, from one that began the step, binds a log write. -/
theorem Fixed.write {r₀ v : Term} (fixed : Fixed r₀ v) (begun : Begun r₀) : ∃ W, Bound "log_write" v W := by
  obtain ⟨L₀, log⟩ := begun.1
  obtain ⟨W, -, hw, -, -⟩ := fixed.2 L₀ log begun.2
  exact ⟨W, hw⟩

/-- Emitting an effect other than a send. -/
theorem emit_other {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v x : Term}
    (post : PostAt A ids p r₀ s s' v) (notSend : NotSend x) :
    Yields (PostAt A ids p r₀ s s') (Elixir.Vsr.Replica.«emit/2» v x) := by
  obtain ⟨steps, abs, mem, fixed, L, effects, ok⟩ := post
  obtain ⟨E, rfl⟩ := abs.map
  unfold Elixir.Vsr.Replica.«emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Yields_ok]
  exact ⟨steps, abs.put _, mem.put _, fixed.put _, x :: L, Bound.put_same, ok.other notSend⟩

/-- Emitting a send of a message the network holds. -/
theorem emit_send {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v to m : Term}
    {M : Vrr.Msg Term} (post : PostAt A ids p r₀ s s' v) (abs : MsgAbs ids to m M) (mem' : M ∈ s'.msgs) :
    Yields (PostAt A ids p r₀ s s') (Elixir.Vsr.Replica.«emit/2» v (.tuple #[.atom "send", to, m])) := by
  obtain ⟨steps, abs', mem, fixed, L, effects, ok⟩ := post
  obtain ⟨E, rfl⟩ := abs'.map
  unfold Elixir.Vsr.Replica.«emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Yields_ok]
  exact ⟨steps, abs'.put _, mem.put _, fixed.put _, _ :: L, Bound.put_same, ok.send abs mem'⟩

theorem reverse_eq (d : Dispatcher) (l : List Term) :
    Elixir.Enum.«reverse/1» d (Term.list l) = .ok (Term.list l.reverse) := by
  unfold Elixir.Enum.«reverse/1»
  match l with
  | [] => rfl
  | [_] => rfl
  | [_, _] => rfl
  | x :: y :: z :: rest =>
    simp only [Term.list]
    have tail : Term.cons z (Term.list rest) = Term.list (z :: rest) := by simp [Term.list]
    have head : Term.cons y (Term.cons x Term.nil) = Term.list [y, x] := by simp [Term.list]
    rw [tail, head, Erlang.lists.«reverse/2_lists»]
    simp

/-- The durable state of a replica in the model state `ps`, as
`durable_state/1` builds it. -/
def durableTerm (ps : Vrr.ProcState Term) : Term :=
  .map [(.atom "view_number", .integer ps.viewNum), (.atom "status", statusTerm ps.status),
    (.atom "last_normal_view", .integer ps.lastNormalView), (.atom "commit_number", .integer ps.commitNum),
    (.atom "do_view_change_sent", boolTerm ps.dvcSent)]

open Elixir.Vsr.Replica in
theorem durable_of_abs {v : Term} {ps : Vrr.ProcState Term} (abs : Abs v ps) :
    «durable_state/1» v = .ok (durableTerm ps) := by
  unfold «durable_state/1»
  simp only [abs.view, abs.status, abs.lnv, abs.commit, abs.dvc, Except.pure_eq_ok, Except.ok_bind]
  rfl

theorem durable_bound {v : Term} {ps : Vrr.ProcState Term} (abs : Abs v ps) :
    ∀ key ∈ durableKeys, ∀ x, Bound key v x → Bound key (durableTerm ps) x := by
  intro key hk x h
  simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
  rcases hk with rfl | rfl | rfl | rfl | rfl
  · obtain rfl : x = _ := (List.cons.inj (h.symm.trans abs.view)).1
    exact bound_iff.mpr (by simp [Term.mapLookup])
  · obtain rfl : x = _ := (List.cons.inj (h.symm.trans abs.status)).1
    exact bound_iff.mpr (by simp [Term.mapLookup])
  · obtain rfl : x = _ := (List.cons.inj (h.symm.trans abs.lnv)).1
    exact bound_iff.mpr (by simp [Term.mapLookup])
  · obtain rfl : x = _ := (List.cons.inj (h.symm.trans abs.commit)).1
    exact bound_iff.mpr (by simp [Term.mapLookup])
  · obtain rfl : x = _ := (List.cons.inj (h.symm.trans abs.dvc)).1
    exact bound_iff.mpr (by simp [Term.mapLookup])

theorem eq_cases (a b : Term) :
    Erlang.erlang.«==/2» a b = .ok Term.true ∨ Erlang.erlang.«==/2» a b = .ok Term.false := by
  unfold Erlang.erlang.«==/2»; split <;> simp

theorem statusTerm_inj {a b : Vrr.Status} (h : statusTerm a = statusTerm b) : a = b := by
  cases a <;> cases b <;> simp_all [statusTerm]

theorem boolTerm_inj {a b : Bool} (h : boolTerm a = boolTerm b) : a = b := by
  cases a <;> cases b <;> simp_all [boolTerm]

/-- Equal durable states, in Erlang's `==`, are of equal model fields. -/
theorem durable_same {ps ps' : Vrr.ProcState Term}
    (h : Erlang.erlang.«==/2» (durableTerm ps') (durableTerm ps) = .ok Term.true) :
    ps'.viewNum = ps.viewNum ∧ ps'.status = ps.status ∧ ps'.lastNormalView = ps.lastNormalView ∧
      ps'.commitNum = ps.commitNum ∧ ps'.dvcSent = ps.dvcSent := by
  simp only [Erlang.erlang.«==/2», Term.equal_eq_decide, decide_eq_true_eq] at h
  split at h
  case isFalse => simp [Term.true, Term.false] at h
  rename_i equal
  have rel := Term.lookup_of_map_compare_eq _ _ equal
  have view := rel (.atom "view_number")
  have status := rel (.atom "status")
  have lnv := rel (.atom "last_normal_view")
  have commit := rel (.atom "commit_number")
  have dvc := rel (.atom "do_view_change_sent")
  simp [Term.mapLookup] at view status lnv commit dvc
  refine ⟨by exact_mod_cast view, ?_, by exact_mod_cast lnv, by exact_mod_cast commit, ?_⟩
  · cases h₁ : ps'.status <;> cases h₂ : ps.status <;> simp_all [statusTerm]
  · cases h₁ : ps'.dvcSent <;> cases h₂ : ps.dvcSent <;> simp_all [boolTerm]

/-- Read a field: it returns or raises. -/
macro "read_any" : tactic =>
  `(tactic| refine read_total _ _ _
      (by first | (simp; done) | fallback | (split <;> first | (simp; done) | fallback)) fun _ => ?_)

theorem Disk.apply_quiet (k : Disk) {x : Term} (h : ∀ D W, x ≠ .tuple #[.atom "persist", D, W]) :
    k.apply x = k := by
  unfold Disk.apply
  split
  · exact absurd rfl (h _ _)
  · rfl

theorem Disk.write_quiet (k : Disk) :
    ∀ {X : List Term}, (∀ D W, Term.tuple #[.atom "persist", D, W] ∉ X) → k.write X = k
  | [], _ => rfl
  | x :: X, h => by
    simp only [Disk.write, List.foldl_cons]
    rw [Disk.apply_quiet k (fun D W eq => h D W (eq ▸ List.mem_cons_self))]
    exact Disk.write_quiet k (fun D W m => h D W (List.mem_cons_of_mem _ m))

theorem list_eq : ∀ {a b : List Term}, Term.list a = Term.list b → a = b
  | [], [], _ => rfl
  | x :: xs, y :: ys, h => by
    simp only [Term.list, Term.cons.injEq] at h
    obtain ⟨rfl, h⟩ := h
    rw [list_eq (a := xs) (b := ys) h]
  | [], _ :: _, h => by simp [Term.list] at h
  | _ :: _, [], h => by simp [Term.list] at h

theorem bound_same {k : String} {v x y : Term} (h₁ : Bound k v x) (h₂ : Bound k v y) : x = y :=
  (List.cons.inj (h₁.symm.trans h₂)).1

/-- Replicas of equal durable fields bind them alike. -/
theorem durable_transfer {v v' : Term} {ps ps' : Vrr.ProcState Term} (abs : Abs v ps) (abs' : Abs v' ps')
    (same : ps'.viewNum = ps.viewNum ∧ ps'.status = ps.status ∧ ps'.lastNormalView = ps.lastNormalView ∧
      ps'.commitNum = ps.commitNum ∧ ps'.dvcSent = ps.dvcSent) :
    ∀ key ∈ durableKeys, ∀ x, Bound key v' x → Bound key v x := by
  obtain ⟨h₁, h₂, h₃, h₄, h₅⟩ := same
  intro key hk x h
  simp only [durableKeys, List.mem_cons, List.not_mem_nil, or_false] at hk
  rcases hk with rfl | rfl | rfl | rfl | rfl
  · obtain rfl := bound_same h abs'.view; rw [h₁]; exact abs.view
  · obtain rfl := bound_same h abs'.status; rw [h₂]; exact abs.status
  · obtain rfl := bound_same h abs'.lnv; rw [h₃]; exact abs.lnv
  · obtain rfl := bound_same h abs'.commit; rw [h₄]; exact abs.commit
  · obtain rfl := bound_same h abs'.dvc; rw [h₅]; exact abs.dvc

theorem initial_transfer {v v' : Term} {ps' : Vrr.ProcState Term} (abs' : Abs v' ps')
    (transfer : ∀ key ∈ durableKeys, ∀ x, Bound key v' x → Bound key v x) (init : Initial v) : Initial v' := by
  have get : ∀ key ∈ durableKeys, ∀ y x, Bound key v y → Bound key v' x → Bound key v' y :=
    fun key hk y x hy hx => by
      obtain rfl := bound_same (transfer key hk x hx) hy
      exact hx
  exact ⟨get _ (by decide) _ _ init.1 abs'.view, get _ (by decide) _ _ init.2.1 abs'.status,
    get _ (by decide) _ _ init.2.2.1 abs'.lnv, get _ (by decide) _ _ init.2.2.2.1 abs'.commit,
    get _ (by decide) _ _ init.2.2.2.2 abs'.dvc⟩

/-- What a step from the system `s` leaves: a replica and its effects, which
refine steps of `p` from `s` (`step_yields`). -/
def StepOut (A : Term → Prop) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r : Term) (s : Vrr.Sys c Term) (out : Term) : Prop :=
  ∃ r₁ e₁, out = .tuple #[r₁, e₁] ∧
      ∃ s', Steps A p s s' ∧ Abs r₁ (s'.procs p) ∧ Mem ids p r₁ s' ∧ Sent ids e₁ s'.msgs (Vrr.committed (s'.procs p)) ∧ FixedKeys r r₁ ∧
        Bound "effects" r₁ .nil ∧ Bound "log_write" r₁ (.atom "nil") ∧ DiskStep r r₁ e₁

open Elixir.Vsr.Replica in
/-- A step from the system `s`, of a replica whose last step has been carried
out, returns, and refines the model, when its handler, `route/2`, returns a
state of the model reached by steps of `p` that sent every modelled message;
and its one write keeps the disk holding the replica (§8). -/
theorem step_yields {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e : Term} {s : Vrr.Sys c Term} (abs₀ : Abs r (s.procs p))
    (struct₀ : Bound "__struct__" r (.atom "Elixir.Vsr.Replica")) (effects₀ : Bound "effects" r .nil)
    (write₀ : Bound "log_write" r (.atom "nil"))
    (route : Yields (Post A ids p r s) («route/2» d e r)) :
    Yields (StepOut A ids p r s) («step/2» d r e) := by
  show Yields (fun out => ∃ r₁ e₁, out = .tuple #[r₁, e₁] ∧
        ∃ s', Steps A p s s' ∧ Abs r₁ (s'.procs p) ∧ Mem ids p r₁ s' ∧ Sent ids e₁ s'.msgs (Vrr.committed (s'.procs p)) ∧ FixedKeys r r₁ ∧
          Bound "effects" r₁ .nil ∧ Bound "log_write" r₁ (.atom "nil") ∧ DiskStep r r₁ e₁) _
  obtain ⟨R, rfl⟩ := abs₀.map
  have matched : Term.getMapKeys [.atom "__struct__", .atom "effects", .atom "log_write"] (.map R) =
      [.atom "Elixir.Vsr.Replica", .nil, .atom "nil"] := by
    rw [Term.getMapKeys_map]
    simp [List.mapM_cons, lookup_of_bound struct₀, lookup_of_bound effects₀, lookup_of_bound write₀]
  unfold «step/2»
  simp only [matched]
  · refine Yields.bind route fun v post => ?_
    obtain ⟨s', steps, abs', mem', fixed, L, effects, ok⟩ := post
    obtain ⟨E, rfl⟩ := abs'.map
    simp only [effects, Except.pure_eq_ok, Except.ok_bind, reverse_eq, durable_of_abs abs',
      durable_of_abs abs₀]
    obtain ⟨Lr, logr, -⟩ := abs₀.log
    obtain ⟨W, Lv, hw, hl, written⟩ := fixed.2 Lr logr write₀
    have hw₁ : Bound "log_write" (.map (Term.mapPut (.atom "effects") .nil E)) W := hw.put (by decide)
    simp only [hw, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound effects,
      update_bound hw₁]
    have abs₁ := (abs'.put (k := "effects") .nil).put (k := "log_write") (.atom "nil")
    have mem₁ := (mem'.put (k := "effects") .nil).put (k := "log_write") (.atom "nil")
    have keys₁ := (fixed.1.put (k := "effects") .nil).put (k := "log_write") (.atom "nil")
    have eff₁ : Bound "effects" (.map (Term.mapPut (.atom "log_write") (.atom "nil")
        (Term.mapPut (.atom "effects") .nil E))) .nil := Bound.put_same.put (by decide)
    have log₁ : Bound "log" (.map (Term.mapPut (.atom "log_write") (.atom "nil")
        (Term.mapPut (.atom "effects") .nil E))) (Term.list Lv) := (hl.put (by decide)).put (by decide)
    have quiet : ∀ k : Disk, ∀ j, k.write (L.reverse.take j) = k := fun k j =>
      Disk.write_quiet k fun D W' h => ok.2.1 D W' (List.mem_reverse.mp (List.mem_of_mem_take h))
    have quiet' : ∀ k : Disk, k.write L.reverse = k := fun k =>
      Disk.write_quiet k fun D W' h => ok.2.1 D W' (List.mem_reverse.mp h)
    have sent : ∀ X : List Term, (∀ x ∈ X, ∀ to m, x ≠ .tuple #[.atom "send", to, m]) →
        (∀ x ∈ X, ∀ client m, x ≠ .tuple #[.atom "reply", client, m]) →
        Sent ids (Term.list (X ++ L.reverse)) s'.msgs (Vrr.committed (s'.procs p)) := fun X notSend notReply =>
      ⟨_, rfl, fun to m h => by
        rcases List.mem_append.mp h with h | h
        · exact absurd rfl (notSend _ h to m)
        · exact ok.1 to m (List.mem_reverse.mp h),
       fun client m h struct => by
        rcases List.mem_append.mp h with h | h
        · exact absurd rfl (notReply _ h client m)
        · exact ok.2.2 client m (List.mem_reverse.mp h) struct⟩
    -- The step writes: one persist of the durable state and the log write, first.
    have persist : Yields (fun out => ∃ r₁ e₁, out = .tuple #[r₁, e₁] ∧
        ∃ s', Steps A p s s' ∧ Abs r₁ (s'.procs p) ∧ Mem ids p r₁ s' ∧ Sent ids e₁ s'.msgs (Vrr.committed (s'.procs p)) ∧
          FixedKeys (.map R) r₁ ∧ Bound "effects" r₁ .nil ∧ Bound "log_write" r₁ (.atom "nil") ∧
            DiskStep (.map R) r₁ e₁)
        (.ok (.tuple #[.map (Term.mapPut (.atom "log_write") (.atom "nil") (Term.mapPut (.atom "effects") .nil E)),
          .cons (.tuple #[.atom "persist", durableTerm (s'.procs p), W]) (Term.list L.reverse)])) := by
      rw [Yields_ok]
      refine ⟨_, _, rfl, s', steps, abs₁, mem₁, ?_, keys₁, eff₁, Bound.put_same,
        .tuple #[.atom "persist", durableTerm (s'.procs p), W] :: L.reverse, rfl, fun k disk => ?_⟩
      · exact sent [_] (by simp) (by simp)
      obtain ⟨klog, -⟩ := disk
      obtain rfl : k.log = Lr := list_eq (bound_same klog logr)
      have apply : k.apply (.tuple #[.atom "persist", durableTerm (s'.procs p), W]) =
          ⟨durableTerm (s'.procs p), Lv⟩ := by
        simp [Disk.apply, written]
      refine ⟨?_, fun i hi => ?_⟩
      · simp only [Disk.write, List.foldl_cons, apply]
        rw [show List.foldl Disk.apply _ L.reverse = Disk.write _ L.reverse from rfl, quiet']
        exact ⟨log₁, Or.inr ⟨_, rfl, durable_bound abs₁⟩⟩
      · obtain ⟨j, rfl⟩ : ∃ j, i = j + 1 := ⟨i - 1, by omega⟩
        simp only [List.take_succ_cons, Disk.write, List.foldl_cons, apply]
        rw [show List.foldl Disk.apply _ (L.reverse.take j) = Disk.write _ (L.reverse.take j) from rfl,
          show List.foldl Disk.apply _ L.reverse = Disk.write _ L.reverse from rfl, quiet, quiet']
    rcases eq_cases (durableTerm (s'.procs p)) (durableTerm (s.procs p)) with same | differ
    · rw [same]
      simp only [Term.true, Except.andAlso_true]
      rcases eq_cases W (.atom "nil") with nil | some
      · rw [nil]
        simp only [Term.true, Except.ok_bind, Yields_ok]
        have hW : W = .atom "nil" := by
          simpa [Erlang.erlang.«==/2», Term.equal_eq_decide, Term.true, Term.false] using nil
        subst hW
        obtain rfl : Lv = Lr := by simpa [writeLog] using written.symm
        refine ⟨_, _, rfl, s', steps, abs₁, mem₁, by simpa using sent [] (by simp) (by simp), keys₁, eff₁, Bound.put_same,
          L.reverse, rfl, fun k disk => ?_⟩
        obtain ⟨klog, kdur⟩ := disk
        obtain rfl : k.log = Lv := list_eq (bound_same klog logr)
        have transfer := durable_transfer abs₀ abs₁ (durable_same same)
        refine ⟨⟨by rw [quiet']; exact log₁, ?_⟩, fun i _ => by rw [quiet, quiet']⟩
        rw [quiet']
        rcases kdur with ⟨hnil, hlog, init⟩ | ⟨D, hD, binds⟩
        · exact Or.inl ⟨hnil, hlog, initial_transfer abs₁ transfer init⟩
        · exact Or.inr ⟨D, hD, fun key hk x h => binds key hk x (transfer key hk x h)⟩
      · rw [some]
        simp only [Term.false, Except.ok_bind]
        exact persist
    · rw [differ]
      simp only [Term.false, Except.andAlso_false, Except.ok_bind]
      exact persist

open Elixir.Vsr.Replica in
/-- A step that returns from the system `s` passed the replica's match, and
its handler returned. -/
theorem step_matched {d : Dispatcher} {r e x : Term} (stepped : «step/2» d r e = .ok x) :
    Bound "__struct__" r (.atom "Elixir.Vsr.Replica") ∧ Bound "effects" r .nil ∧
      Bound "log_write" r (.atom "nil") ∧ ∃ v, «route/2» d e r = .ok v := by
  unfold «step/2» at stepped
  simp only [] at stepped
  split at stepped
  · rename_i matched
    obtain ⟨R, rfl, -, found⟩ := Term.getMapKeys_eq_cons matched
    have bound : ∀ k x, (Term.atom k, x) ∈ [(Term.atom "__struct__", Term.atom "Elixir.Vsr.Replica"),
        (.atom "effects", .nil), (.atom "log_write", .atom "nil")] → Bound k (.map R) x := fun k x h => by
      unfold Bound
      rw [Term.getMapKeys_single, found _ h]
      rfl
    refine ⟨bound _ _ (by simp), bound _ _ (by simp), bound _ _ (by simp), ?_⟩
    cases h : «route/2» d e (.map R) with
    | ok v => exact ⟨v, rfl⟩
    | error => simp [h] at stepped
  · simp at stepped

open Elixir.Vsr.Replica in
/-- A step from the system `s` refines the model when its handler, `route/2`,
leaves a state of the model reached by steps of `p` that sent every modelled
message; and its one write keeps the disk holding the replica (§8). -/
theorem refines_at {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs : Term} {s : Vrr.Sys c Term} (abs₀ : Abs r (s.procs p))
    (route : Returns (Post A ids p r s) («route/2» d e r))
    (stepped : «step/2» d r e = .ok (.tuple #[r', effs])) :
    ∃ s', Steps A p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs (Vrr.committed (s'.procs p)) ∧ FixedKeys r r' ∧
      Bound "effects" r' .nil ∧ Bound "log_write" r' (.atom "nil") ∧ DiskStep r r' effs := by
  obtain ⟨struct₀, effects₀, write₀, v, routed⟩ := step_matched stepped
  rw [routed, Returns_ok] at route
  obtain ⟨_, out, holds⟩ := (step_yields abs₀ struct₀ effects₀ write₀ (by rw [routed, Yields_ok]; exact route)).elim
  rw [stepped] at out
  cases out
  obtain ⟨r₁, e₁, same, rest⟩ := holds
  simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at same
  obtain ⟨rfl, rfl⟩ := same
  exact rest

open Elixir.Vsr.Replica in
/-- A step refines the model when its handler does, from every system. -/
theorem refines_of_route {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {known : List (Vrr.Msg Term)} {r e r' effs : Term}
    (route : ∀ s : Vrr.Sys c Term, Abs r (s.procs p) → Mem ids p r s → (∀ M ∈ known, M ∈ s.msgs) →
      Returns (Post A ids p r s) («route/2» d e r))
    (stepped : «step/2» d r e = .ok (.tuple #[r', effs])) : Refines A ids p known r r' effs :=
  fun s abs mem known' => refines_at abs (route s abs mem known') stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
