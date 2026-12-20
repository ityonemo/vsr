module

public import Refine.Has

@[expose] public section

/-! A step on PREPARE refines the model's `acceptPrepare` (§5.3). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

/-- The keys appending a log entry changes. -/
def appendKeys : List String := ["log", "op_number", "client_table", "log_write"]

open Elixir.Vsr.Replica in
theorem append_keeps {v : Term} {L : List Term} {O : Int} {C : Term}
    (base : Base v L O C) {entry : Term} {k : Int} (opn : Bound "op_number" entry (.integer k)) :
    Returns (fun v' => Base v' (L ++ [entry]) k C ∧ Keeps appendKeys v v') («append_log_entry/2» v entry) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «append_log_entry/2»
  simp only [base.log, opn, table, Except.pure_eq_ok, Except.ok_bind]
  rw [append_list]
  simp only [Except.ok_bind]
  refine Returns.bind (record_request_map T entry) fun t mapped => ?_
  obtain ⟨T', rfl⟩ := mapped
  read_any
  refine Returns.bind (pending_append_total _ _) fun lw _ => ?_
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  iterate 3 refine update_then ?_
  refine update_returns ⟨(((base.put_log _).put_op _).put_table _).put, fun k hk x h => ?_⟩
  simp only [appendKeys, List.mem_cons, List.not_mem_nil, or_false, not_or] at hk
  exact (((h.put (Ne.symm hk.1)).put (Ne.symm hk.2.1)).put (Ne.symm hk.2.2.1)).put (Ne.symm hk.2.2.2)

open Elixir.Vsr.Replica in
/-- `pending_append/2` extends a log write by the entry it appends. -/
theorem pending_written {W : Term} {L₀ L : List Term} (entry : Term) (h : writeLog W L₀ = some L) :
    ∃ W', «pending_append/2» W entry = .ok W' ∧ writeLog W' L₀ = some (L ++ [entry]) := by
  unfold writeLog at h
  split at h
  · cases h
    exact ⟨_, rfl, by simp [writeLog, termList]⟩
  · rename_i es
    cases hes : termList es with
    | none => simp [hes] at h
    | some l =>
      simp only [hes, Option.map_some, Option.some.injEq] at h
      subst h
      obtain rfl := termList_eq hes
      exact ⟨.tuple #[.atom "append", Term.list (l ++ [entry])], by simp [«pending_append/2»],
        by simp [writeLog]⟩
  · rename_i es
    obtain rfl := termList_eq h
    exact ⟨.tuple #[.atom "replace", Term.list (L ++ [entry])], by simp [«pending_append/2»],
      by simp [writeLog]⟩
  · simp at h

open Elixir.Vsr.Replica in
theorem append_writes {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) {entry W W' : Term}
    {k : Int} (opn : Bound "op_number" entry (.integer k)) (hw : Bound "log_write" v W)
    (pend : «pending_append/2» W entry = .ok W') :
    Returns (fun v' => Bound "log" v' (Term.list (L ++ [entry])) ∧ Bound "log_write" v' W')
      («append_log_entry/2» v entry) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T, table⟩ := base.table
  unfold «append_log_entry/2»
  simp only [base.log, opn, table, Except.pure_eq_ok, Except.ok_bind]
  rw [append_list]
  simp only [Except.ok_bind]
  refine Returns.bind (record_request_map T entry) fun t mapped => ?_
  obtain ⟨T', rfl⟩ := mapped
  simp only [hw, pend, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  iterate 3 refine update_then ?_
  refine update_returns ⟨?_, Bound.put_same⟩
  exact ((Bound.put_same.put (by decide)).put (by decide)).put (by decide)

open Elixir.Vsr.Replica in
/-- Appending an entry keeps the log write taking the step's first log to
the replica's. -/
theorem append_written {r₀ v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C) {entry : Term}
    {k : Int} (opn : Bound "op_number" entry (.integer k)) (written : Written r₀ v) :
    Returns (Written r₀) («append_log_entry/2» v entry) := by
  by_cases pre : ∃ L₀, Bound "log" r₀ (Term.list L₀) ∧ Bound "log_write" r₀ (.atom "nil")
  · obtain ⟨L₀, log₀, write₀⟩ := pre
    obtain ⟨W, L', hw, hl, eq⟩ := written L₀ log₀ write₀
    obtain rfl : L' = L := list_eq (bound_same hl base.log)
    obtain ⟨W', pend, eq'⟩ := pending_written entry eq
    refine (append_writes base opn hw pend).mono fun v' ⟨log', write'⟩ L₁ log₁ write₁ => ?_
    obtain rfl : L₁ = L₀ := list_eq (bound_same log₁ log₀)
    exact ⟨W', _, write', log', eq'⟩
  · exact (append_keeps base opn).mono fun _ _ L₀ log₀ write₀ => absurd ⟨L₀, log₀, write₀⟩ pre

open Elixir.Vsr.Replica in
/-- Appending a keyed entry records its request: the table agrees with the
longer log. -/
theorem append_table {v : Term} {L : List Term} {O : Int} {C : Term} {T : List (Term × Term)}
    (base : Base v L O C) (bound : Bound "client_table" v (.map T)) (ok : TableOk T L) {entry : Term}
    {k : Int} (opn : Bound "op_number" entry (.integer k)) (keyed : Keyed entry) :
    Returns (fun v' => ∃ T', Bound "client_table" v' (.map T') ∧ TableOk T' (L ++ [entry]) ∧ FromTable T T')
      («append_log_entry/2» v entry) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «append_log_entry/2»
  simp only [base.log, opn, bound, Except.pure_eq_ok, Except.ok_bind]
  rw [append_list]
  simp only [Except.ok_bind]
  refine Returns.bind (record_request_ok ok keyed).returns fun t ⟨T', ht, ok', from'⟩ => ?_
  subst ht
  read_any
  refine Returns.bind (pending_append_total _ _) fun lw _ => ?_
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  iterate 3 refine update_then ?_
  refine update_returns ⟨T', ?_, ok', from'⟩
  repeat (first | exact Bound.put_same | refine Bound.put ?_ (by decide))

open Elixir.Vsr.Replica in
/-- A handler's replica, from one that began the step, binds a log write an
entry can be appended to. -/
theorem Fixed.pending {r₀ v : Term} (fixed : Fixed r₀ v) (begun : Begun r₀) (entry : Term) :
    ∃ W W', Bound "log_write" v W ∧ «pending_append/2» W entry = .ok W' := by
  obtain ⟨L₀, log⟩ := begun.1
  obtain ⟨W, L, hw, -, eq⟩ := fixed.2 L₀ log begun.2
  obtain ⟨W', pend, -⟩ := pending_written entry eq
  exact ⟨W, W', hw, pend⟩

open Elixir.Vsr.Replica in
/-- Appending a keyed entry to a log with a log write raises nothing. -/
theorem append_yields {v : Term} {L : List Term} {O : Int} {C : Term} {T : List (Term × Term)}
    (base : Base v L O C) (bound : Bound "client_table" v (.map T)) (ok : TableOk T L) {entry W W' : Term}
    {k : Int} (opn : Bound "op_number" entry (.integer k)) (keyed : Keyed entry) (hw : Bound "log_write" v W)
    (pend : «pending_append/2» W entry = .ok W') :
    Yields (fun _ => True) («append_log_entry/2» v entry) := by
  obtain ⟨entries, rfl⟩ := base.map
  have hlog := base.log
  have hop := base.op
  unfold «append_log_entry/2»
  simp only [base.log, opn, bound, Except.pure_eq_ok, Except.ok_bind]
  rw [append_list]
  simp only [Except.ok_bind]
  refine Yields.bind (record_request_ok ok keyed) fun t ⟨T', ht, _⟩ => ?_
  subst ht
  simp only [hw, pend, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  iterate 3 (refine yields_update_then ?_ ?_; · refine Exists.intro ?_ ?_; rotate_left; puts)
  refine yields_update ?_ trivial
  refine Exists.intro ?_ ?_; rotate_left; puts

/-- The event PREPARE `v, cmd, n, k`. Its commit-number is at most its
op-number, as in every PREPARE the model sends. -/
structure PrepareEvent (e : Term) (v : Nat) (cmd : Term) (n k : Nat) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.Prepare")
  view : Bound "view" e (.integer v)
  entry : Entry n e cmd
  commit : Bound "commit_number" e (.integer k)

/-- What a normal backup did on the PREPARE of view `v` at the op after its
log, op `n` (§5.3): it is normal in `v` with op-number `n`, and sent
PREPARE-OK for `n` to the primary. -/
def PrepDid (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (v n : Nat) (w : Term) : Prop :=
  Bound "op_number" w (.integer n) ∧ Bound "view_number" w (.integer v) ∧
    Bound "status" w (statusTerm .normal) ∧
    ∃ m, MsgAbs ids (ids (Vrr.primary c v)) m (.prepareOk v n p.val) ∧ Has (sendTerm (ids (Vrr.primary c v)) m) w

open Elixir.Vsr.Replica in
theorem prepare_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {v n k : Nat} {cmd : Term} {L : List Term}
    (event : PrepareEvent e v cmd n k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer (s.procs p).commitNum)) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (effects : Bound "effects" r .nil) (sent : .prepare v cmd n k ∈ s.msgs) (k_le : k ≤ n)
    (C_le : (s.procs p).commitNum ≤ (s.procs p).log.length) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s ∧ Begun r) :
    Ret G (fun w => Post A ids p r s w ∧ ((s.procs p).status = .normal → v = (s.procs p).viewNum →
      p ≠ Vrr.primary c v → n = (s.procs p).log.length + 1 → PrepDid ids p v n w))
      («prepare_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  obtain ⟨client, request, op, opn, client_id, request_number, operation, rfl⟩ := event.entry
  unfold «prepare_impl/2»
  simp only [event.struct, event.view, normal_message_view_eq abs, Except.pure_eq_ok, Except.ok_bind]
  have effects0 : Bound "effects" (.map E) (Term.list []) := effects
  unfold nmv
  by_cases normal : (s.procs p).status = .normal
  case neg =>
    simp only [normal, ne_eq, not_false_eq_true, ↓reduceIte, Ret_ok]
    exact ⟨⟨s, PostAt.start abs mem effects⟩, fun h => by first | exact h.elim | exact absurd h normal⟩
  by_cases old : v < (s.procs p).viewNum
  · simp only [normal, old, ne_eq, not_true_eq_false, ↓reduceIte, Ret_ok]
    exact ⟨⟨s, PostAt.start abs mem effects⟩, fun _ h => by omega⟩
  by_cases later : (s.procs p).viewNum < v
  · simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, named.primary_for_view,
      Except.ok_bind]
    exact Yields.ret ((later_post depth named abs mem effects normal later sent rfl).mono
      fun _ h => ⟨h, fun _ h => by omega⟩)
  have current : v = (s.procs p).viewNum := by omega
  subst current
  simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, reset_timer_eq named abs effects0,
    Except.ok_bind]
  have abs_h := abs.put (k := "effects") (Term.list [timerEffect p (s.procs p)])
  have named_h := named.put (k := "effects") (Term.list [timerEffect p (s.procs p)])
  have base_h := base.put_effects [timerEffect p (s.procs p)]
  have mem_h := mem.put (k := "effects") (Term.list [timerEffect p (s.procs p)])
  have effects_h : Bound "effects" (.map (Term.mapPut (.atom "effects")
      (Term.list [timerEffect p (s.procs p)]) E)) (Term.list [timerEffect p (s.procs p)]) := Bound.put_same
  have sends_h : SendsOk ids [timerEffect p (s.procs p)] s.msgs (Vrr.committed (s.procs p)) :=
    (SendsOk.nil _ _ _).other (timerEffect_notSend _ _)
  have fixed_h : Fixed (.map E) (.map (Term.mapPut (.atom "effects") (Term.list [timerEffect p (s.procs p)]) E)) :=
    (Fixed.refl _).put _
  have post_h : PostAt A ids p (.map E) s s _ := ⟨.refl, abs_h, mem_h, fixed_h, _, effects_h, sends_h⟩
  unfold «accept_prepare/2»
  rw [primary?_eq named_h abs_h, Except.ok_bind]
  by_cases pr : p = Vrr.primary c (s.procs p).viewNum
  · have yes : decide (p = Vrr.primary c (s.procs p).viewNum) = true := decide_eq_true pr
    have guard : Except.andAlso (Erlang.erlang.«/=/2» (.atom "true") (.atom "nil"))
        (Erlang.erlang.«/=/2» (.atom "true") (.atom "false")) = .ok (.atom "true") := by rfl
    simp only [yes, boolTerm, guard, Except.guard_ok, Except.pure_eq_ok, Ret_ok]
    exact ⟨⟨s, post_h⟩, fun _ _ h => absurd pr h⟩
  have no : decide (p = Vrr.primary c (s.procs p).viewNum) = false := decide_eq_false pr
  have guard : Except.andAlso (Erlang.erlang.«/=/2» (.atom "false") (.atom "nil"))
      (Erlang.erlang.«/=/2» (.atom "false") (.atom "false")) = .ok (.atom "false") := by rfl
  simp only [no, boolTerm, guard, Except.guard_ok, opn, base_h.op, Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«=</2_integers», Erlang.erlang.«>/2_integers», Erlang.erlang.«+/2_integers»,
    Erlang.erlang.«==/2_integers»]
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have hlen := logAbs.length
  split
  · rename_i h; simp at h
  by_cases dup : (n : Int) ≤ L.length
  · simp only [dup, ↓reduceIte, Term.true, Ret_ok]
    exact ⟨⟨s, post_h⟩, fun _ _ _ h => by omega⟩
  simp only [dup, ↓reduceIte, Term.false]
  by_cases gap : (L.length : Int) + 1 < n
  · simp only [gap, ↓reduceIte, Term.true]
    unfold «request_missing_operations/1»
    simp only [base_h.op, primary_eq named_h abs_h, Except.pure_eq_ok, Except.ok_bind]
    let s₁ : Vrr.Sys c Term :=
      ⟨s.procs, s.msgs ++ [.getState (s.procs p).viewNum (s.procs p).log.length p.val]⟩
    have step : Vrr.Step p s s₁ :=
      Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <| Or.inr <|
        Or.inr <| Or.inl ⟨normal, rfl, rfl⟩
    have post₁ : PostAt A ids p (.map E) s s₁ _ :=
      ⟨Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), abs_h, mem_h.mono rfl fun M h => List.mem_append_left _ h, fixed_h, _, effects_h,
        sends_h.mono fun M h => List.mem_append_left _ h⟩
    have n_eq : ((L.length : Int)) = (((s.procs p).log.length : Nat) : Int) := by rw [hlen]
    rw [n_eq]
    refine Yields.ret <| (send_get_state_post (q := Vrr.primary c (s.procs p).viewNum) post₁ named_h abs_h.view
      fun _ => ?_).mono fun _ h => ⟨h.post, fun _ _ _ h => by omega⟩
    simp [s₁]
  have next : (n : Int) = L.length + 1 := by omega
  simp only [gap, next, ↓reduceIte, Term.false, Term.true, Int.lt_irrefl, event.view, operation, client_id,
    request_number, event.commit, Except.pure_eq_ok, Except.ok_bind]
  let entry : Term := .map [(.atom "__struct__", .atom "Elixir.Vsr.LogEntry"), (.atom "view", .integer (s.procs p).viewNum),
    (.atom "op_number", .integer ((L.length : Int) + 1)), (.atom "operation", op), (.atom "client_id", client),
    (.atom "request_number", request)]
  have opn' : Bound "op_number" entry (.integer ((L.length : Int) + 1)) := by
    simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup]
  have entryAbs : Entry n entry (.tuple #[client, request, op]) :=
    ⟨client, request, op, by rw [next] at *; exact opn', by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup],
      by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup],
      by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup], rfl⟩
  obtain ⟨T, Lt, tb, lb, okT⟩ := abs_h.table
  rw [list_inj (bound_unique lb base_h.log)] at okT
  have keyedE : Keyed entry := ⟨client, request, by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup],
    by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup]⟩
  have app := ((append_keeps base_h opn').and (append_table base_h tb okT opn' keyedE)).and
    (append_written base_h opn' fixed_h.2)
  refine Ret.bind (Ret.intro app fun g => ?_) fun v₁ ⟨⟨⟨base₁, keeps₁⟩, T₁, tb₁, ok₁, from₁⟩, written₁⟩ => ?_
  · obtain ⟨W, W', hw, pend⟩ := fixed_h.pending (strict g).2 entry
    exact ((append_yields base_h tb okT opn' keyedE hw pend).and_returns app).mono fun _ h => h.2
  let cmd' : Term := .tuple #[client, request, op]
  let ps₁ : Vrr.ProcState Term :=
    { s.procs p with
      log := (s.procs p).log ++ [cmd']
      commitNum := max (s.procs p).commitNum k }
  have logAbs₂ : LogAbs 1 (L ++ [entry]) ps₁.log := LogAbs.append logAbs (by rw [Nat.add_comm]; exact (⟨(show L.length + 1 = n by omega) ▸ entryAbs, trivial⟩ : LogAbs (L.length + 1) [entry] [cmd']))
  have exec₁ : ExecOk v₁ (ps₁.log.take (s.procs p).commitNum) := by
    have : ps₁.log.take (s.procs p).commitNum = Vrr.committed (s.procs p) := by
      simp only [ps₁, Vrr.committed]; exact List.take_append_of_le_length C_le
    rw [this]
    exact abs_h.exec.transfer (fun I h => keeps₁ _ (by decide) _ h) tb tb₁ from₁
  have len₁ : (L.length : Int) + 1 = (((L ++ [entry]).length : Nat) : Int) := by simp
  obtain ⟨E₁, rfl⟩ := base₁.map
  have n_nat : n = (s.procs p).log.length + 1 := by omega
  have k_le : k ≤ (L ++ [entry]).length := by simp; omega
  let R : Term → Term → Prop := fun client m => Answers client m (Vrr.committed ps₁)
  refine Ret.bind (Q := fun v => Base v (L ++ [entry]) ((L.length : Int) + 1)
      (.integer ↑(max (s.procs p).commitNum k)) ∧ Loud R committedKeys (.map E₁) v ∧
      (∃ T', Bound "client_table" v (.map T') ∧ TableOk T' (L ++ [entry])) ∧ ExecOk v (Vrr.committed ps₁)) ?_
    fun v₂ ⟨base₂, quiet₂, ⟨T₂, tb₂, ok₂⟩, exec₂⟩ => ?_
  · unfold «apply_commit_number/2»
    simp only [base₁.commit, base₁.op, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«=</2_integers»,
      Erlang.erlang.«>/2_integers»]
    by_cases small : (k : Int) ≤ (s.procs p).commitNum
    · have : max (s.procs p).commitNum k = (s.procs p).commitNum := by omega
      simp only [small, ↓reduceIte, Term.true, Ret_ok, this]
      exact ⟨base₁, (Quiet.refl _ _).loud _, ⟨T₁, tb₁, ok₁⟩, by simpa [Vrr.committed, ps₁, this] using exec₁⟩
    · have big : ¬ (L.length : Int) + 1 < k := by simp at k_le; omega
      have le : (k : Int) ≤ L.length + 1 := by simp at k_le; omega
      have : max (s.procs p).commitNum k = k := by omega
      simp only [small, big, le, ↓reduceIte, Term.false, Term.true, this]
      have base₁' : Base (.map E₁) (L ++ [entry]) ((L.length : Int) + 1) (.integer ((s.procs p).commitNum : Nat)) :=
        base₁
      refine (apply_committed2_exec depth base₁' logAbs₂ tb₁ ok₁ exec₁ k k_le (strict := fun g =>
        StrictCommit.of (named_h.keep keeps₁ (by decide) (by decide) (by decide))
          (keeps₁ _ (by decide) _ abs_h.view) (keeps₁ _ (by decide) _ abs_h.status) abs.live fun x hx => by
            rcases List.mem_append.mp hx with hx | hx
            · exact (strict g).1.log p x hx
            · simp only [List.mem_singleton] at hx
              subst hx
              exact (strict g).1.msg sent _ (by simp [Vrr.Msg.cmds, cmd']))).mono fun v ⟨b, l, t, e⟩ => ?_
      have hmax : max (s.procs p).commitNum k = k := by omega
      simp only [R, Vrr.committed, ps₁, hmax, show max ((s.procs p).commitNum : Int) (k : Int) = k by omega]
        at b l e ⊢
      exact ⟨b, l, t, e⟩
  let s₁ : Vrr.Sys c Term := ⟨Vrr.update s.procs p ps₁, s.msgs ++ [.prepareOk (s.procs p).viewNum n p.val]⟩
  have step : Vrr.Step p s s₁ :=
    Or.inr <| Or.inr <| Or.inr <| Or.inl
      ⟨normal, fun h => pr h.symm, _, n, k, sent, n_nat, rfl, rfl⟩
  have same : s₁.procs p = ps₁ := by simp [s₁, Vrr.update]
  have keep : ∀ key x, key ∉ "effects" :: appendKeys ++ committedKeys →
      Bound key (.map (Term.mapPut (.atom "effects") (Term.list [timerEffect p (s.procs p)]) E)) x →
      Bound key v₂ x := fun key x hk h =>
    quiet₂.1 key (fun m => hk ((List.mem_cons.mp m).elim (fun e => e ▸ List.mem_cons_self)
        fun m => List.mem_cons_of_mem _ (List.mem_append_right _ m))) x
      (keeps₁ key (fun m => hk (List.mem_cons_of_mem _ (List.mem_append_left _ m))) x h)
  have keeps₂ : Keeps ("effects" :: appendKeys ++ committedKeys)
      (.map (Term.mapPut (.atom "effects") (Term.list [timerEffect p (s.procs p)]) E)) v₂ :=
    fun key hk x h => keep key x hk h
  have abs₂ : Abs v₂ ps₁ :=
    ⟨keep _ _ (by simp [appendKeys, committedKeys]) abs_h.view,
      keep _ _ (by simp [appendKeys, committedKeys]) abs_h.status, abs.live,
      ⟨L ++ [entry], base₂.log, logAbs₂⟩,
      base₂.commit, keep _ _ (by simp [appendKeys, committedKeys]) abs_h.lnv,
      keep _ _ (by simp [appendKeys, committedKeys]) abs_h.dvc,
      op_bound base₂.op logAbs₂ (by simp), ⟨T₂, _, tb₂, base₂.log, ok₂⟩, exec₂⟩
  have named₂ : Named (disp (depth + 2)) ids p v₂ := named_h.keep keeps₂ (by simp [appendKeys, committedKeys])
    (by simp [appendKeys, committedKeys]) (by simp [appendKeys, committedKeys])
  have mem₂ : Mem ids p v₂ s₁ := (mem_h.keep keeps₂ (by simp [memKeys, appendKeys, committedKeys])).mono
    (by rw [same]) fun _ h => List.mem_append_left _ h
  have effects₁ : Bound "effects" (.map E₁) (Term.list [timerEffect p (s.procs p)]) :=
    keeps₁ _ (by simp [appendKeys]) _ effects_h
  obtain ⟨X, effects₂, quietX⟩ := quiet₂.2 _ effects₁
  have post₂ : PostAt A ids p (.map E) s s₁ v₂ :=
    ⟨Steps.one step (by intro _ _ _ _ h; simp [s₁] at h), by rw [same]; exact abs₂, mem₂, ⟨(fixed_h.1.keep keeps₁).keep quiet₂.1, written₁.keep quiet₂.1⟩, _, effects₂,
      by rw [same]; exact (sends_h.mono (fun _ h => List.mem_append_left _ h)
        (show Vrr.committed (s.procs p) <+: Vrr.committed ps₁ by
          simp only [Vrr.committed, ps₁]
          rw [← List.take_append_of_le_length (l₂ := [cmd']) C_le]
          exact take_prefix _ (Nat.le_max_left _ _))).loud quietX⟩
  have op₂ : Bound "op_number" v₂ (.integer n) := by
    rw [show (n : Int) = L.length + 1 by omega]; exact base₂.op
  refine Yields.ret <| ((send_prepare_ok_post post₂ named₂ (n := n) op₂
    fun _ => by rw [same]; simp [s₁, ps₁]).and_returns (send_prepare_ok_did named₂ abs₂ op₂ base₂)).mono
      fun _ ⟨h, _, keeps, _, has⟩ => ⟨h.post, fun _ _ _ _ => ⟨keeps _ (by decide) _ op₂,
        keeps _ (by decide) _ abs₂.view, keeps _ (by decide) _ (by simpa [ps₁, normal] using abs₂.status),
        has pr⟩⟩

open Elixir.Vsr.Replica in
theorem route_prepare (depth : Nat) {r e : Term} {v n k : Nat} {cmd : Term} (event : PrepareEvent e v cmd n k) :
    «route/2» (disp (depth + 2)) e r = «prepare_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on PREPARE `v, cmd, n, k` refines the model, given that message is
on the network. -/
theorem prepare_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs : Term} {v n k : Nat} {cmd : Term} {L : List Term} {C : Nat}
    (event : PrepareEvent e v cmd n k) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (effects : Bound "effects" r .nil)
    (k_le : k ≤ n) (C_le : C ≤ L.length)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    Refines A ids p [.prepare v cmd n k] r r' effs :=
  refines_of_route (fun s abs mem known => by
    have hC : C = (s.procs p).commitNum := by
      have := bound_unique base.commit abs.commit
      simp only [Term.integer.injEq] at this; omega
    subst hC
    rw [route_prepare depth event]
    obtain ⟨L', log', logAbs⟩ := abs.log
    have hL := list_inj (bound_unique base.log log')
    subst hL
    exact (prepare_post depth event named base abs mem effects (known _ (by simp)) k_le
      (by rw [← logAbs.length]; exact C_le) (G := False) False.elim).returns.mono fun _ h => h.1) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
