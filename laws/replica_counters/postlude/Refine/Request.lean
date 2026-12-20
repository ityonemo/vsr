module

public import Refine.StartView

@[expose] public section

/-! A step on REQUEST refines the model's `clientRequest` (§5.2): the primary
appends a new request and sends PREPARE, and drops or answers an old one. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

theorem LogAbs.mem : ∀ {m : Nat} {L cmds : List Term} {cmd : Term}, LogAbs m L cmds → cmd ∈ cmds →
    ∃ n e, e ∈ L ∧ Entry n e cmd
  | _, [], [], _, _, h => by simp at h
  | m, e :: es, cmd' :: cmds, cmd, ⟨entry, rest⟩, h => by
    rcases List.mem_cons.mp h with rfl | h
    · exact ⟨m, e, List.mem_cons_self, entry⟩
    · obtain ⟨n, e', he', entry'⟩ := LogAbs.mem rest h
      exact ⟨n, e', List.mem_cons_of_mem _ he', entry'⟩
  | _, [], _ :: _, _, abs, _ => abs.elim
  | _, _ :: _, [], _, abs, _ => abs.elim

theorem lt_flip {a b : Term} (less : Erlang.erlang.«</2» b a = .ok Term.true) :
    Erlang.erlang.«</2» a b = .ok Term.false ∧ Erlang.erlang.«==/2» a b = .ok Term.false := by
  simp only [Erlang.erlang.«</2», Erlang.erlang.«==/2», Term.equal_eq_decide] at less ⊢
  rw [Term.compare_swap a b]
  cases hc : Term.compare (Term.fuel b a) b a <;> simp_all [Term.true, Term.false]

/-- A request later than its client's record is not in the log. -/
theorem fresh {T : List (Term × Term)} {L cmds : List Term} (table : TableOk T L) (abs : LogAbs 1 L cmds)
    {client op q : Term}
    (later : Term.mapLookup T client = none ∨
      ∃ rec res : Term, Term.mapLookup T client = some (.tuple #[rec, res]) ∧
        Erlang.erlang.«</2» rec q = .ok Term.true) :
    Term.tuple #[client, q, op] ∉ cmds := by
  intro h
  obtain ⟨n, e, he, client', request', op', -, hc, hr, -, same⟩ := LogAbs.mem abs h
  simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at same
  obtain ⟨rfl, rfl, rfl⟩ := same
  obtain ⟨client'', q'', rec, res, hc', hr', found, le⟩ := table.2 e he
  have := bound_unique hc hc'
  subst this
  have := bound_unique hr hr'
  subst this
  rcases later with none | ⟨rec', res', found', lt⟩
  · rw [found] at none; simp at none
  · rw [found] at found'
    simp only [Option.some.injEq, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at found'
    obtain ⟨rfl, rfl⟩ := found'
    have := Erlang.erlang.«</2_of_=</2_of_</2» le lt
    rw [Erlang.erlang.«</2_irrefl»] at this
    simp [Term.true, Term.false] at this

/-- The event REQUEST `op, c, s` (§4). REQUEST is not a model message: the
model leaves clients out, and its primary may take any new command. -/
structure RequestEvent (e client op q : Term) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.Request")
  client : Bound "client_id" e client
  request : Bound "request_number" e q
  operation : Bound "operation" e op

/-- Emitting an effect whose REPLYs answer their requests in the committed
commands. -/
theorem emit_emits {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term} {v x : Term}
    (post : PostAt A ids p r₀ s s' v)
    (emits : Emits (fun client m => Answers client m (Vrr.committed (s'.procs p))) x) :
    Yields (PostAt A ids p r₀ s s') (Elixir.Vsr.Replica.«emit/2» v x) := by
  obtain ⟨steps, abs, mem, fixed, L, effects, ok⟩ := post
  obtain ⟨E, rfl⟩ := abs.map
  unfold Elixir.Vsr.Replica.«emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects, Yields_ok]
  exact ⟨steps, abs.put _, mem.put _, fixed.put _, x :: L, Bound.put_same, ok.emits emits⟩

/-- What the normal primary did on a new REQUEST for `cmd` (§5.2): its
op-number is one past its log, and it sent PREPARE of `cmd` at that op to every
other replica. -/
def ReqDid (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (ps : Vrr.ProcState Term) (cmd v : Term) : Prop :=
  Bound "op_number" v (.integer (ps.log.length + 1)) ∧ Bound "view_number" v (.integer ps.viewNum) ∧
    Bound "status" v (statusTerm ps.status) ∧ ∃ m, (∀ to, MsgAbs ids to m (.prepare ps.viewNum cmd (ps.log.length + 1) ps.commitNum)) ∧
      ∀ q, q ≠ p → Has (sendTerm (ids q) m) v

open Elixir.Vsr.Replica in
/-- §5.2: the primary appends a new request and sends PREPARE, then commits if
`f = 0`. -/
theorem new_request_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {E Ev : List (Term × Term)} {client op q : Term} {L : List Term}
    (event : RequestEvent (.map Ev) client op q) (named : Named (disp (depth + 2)) ids p (.map E))
    (base : Base (.map E) L L.length (.integer (s.procs p).commitNum)) (abs : Abs (.map E) (s.procs p))
    (mem : Mem ids p (.map E) s) (effects : Bound "effects" (.map E) .nil)
    (normal : (s.procs p).status = .normal) (primary : p = Vrr.primary c (s.procs p).viewNum)
    (new : Term.tuple #[client, q, op] ∉ (s.procs p).log)
    (C_le : (s.procs p).commitNum ≤ (s.procs p).log.length) (asked : A (.tuple #[client, q, op])) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s ∧ Begun (.map E) ∧ GoodOp op) :
    Ret G (fun v => Post A ids p (.map E) s v ∧ ReqDid ids p (s.procs p) (.tuple #[client, q, op]) v)
      («process_new_request/2» (disp (depth + 2)) (.map Ev) (.map E)) := by
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have hlen := logAbs.length
  unfold «process_new_request/2»
  simp only [event.struct, event.client, event.request, event.operation, abs.view, base.op, Except.pure_eq_ok,
    Except.ok_bind, Erlang.erlang.«+/2_integers»]
  let entry : Term := .map [(.atom "__struct__", .atom "Elixir.Vsr.LogEntry"),
    (.atom "view", .integer (s.procs p).viewNum), (.atom "op_number", .integer ((L.length : Int) + 1)),
    (.atom "operation", op), (.atom "client_id", client), (.atom "request_number", q)]
  have opn : Bound "op_number" entry (.integer ((L.length : Int) + 1)) := by
    simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup]
  obtain ⟨T, Lt, tb, lb, okT⟩ := abs.table
  rw [list_inj (bound_unique lb base.log)] at okT
  have keyedE : Keyed entry := ⟨client, q, by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup],
    by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup]⟩
  have app := ((append_keeps base opn).and (append_table base tb okT opn keyedE)).and
    (append_written base opn (Fixed.refl _).2)
  refine Ret.bind (Ret.intro app fun g => ?_) fun v₁ ⟨⟨⟨base₁, keeps₁⟩, T₁, tb₁, ok₁, from₁⟩, written₁⟩ => ?_
  · obtain ⟨W, W', hw, pend⟩ := (Fixed.refl (Term.map E)).pending (strict g).2.1 entry
    exact ((append_yields base tb okT opn keyedE hw pend).and_returns app).mono fun _ h => h.2
  let cmd : Term := .tuple #[client, q, op]
  have entryAbs : Entry (L.length + 1) entry cmd :=
    ⟨client, q, op, by simpa using opn, by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup],
      by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup],
      by simp [entry, Bound, Term.getMapKeys_map, Term.mapLookup], rfl⟩
  let ps := s.procs p
  let ps₁ : Vrr.ProcState Term := { ps with log := ps.log ++ [cmd] }
  let M : Vrr.Msg Term := .prepare ps.viewNum cmd (ps.log.length + 1) ps.commitNum
  let s₁ : Vrr.Sys c Term := ⟨Vrr.update s.procs p ps₁, s.msgs ++ [M]⟩
  have step : Vrr.Step p s s₁ := Or.inl ⟨normal, primary.symm, cmd, new, rfl, rfl⟩
  have same : s₁.procs p = ps₁ := by simp [s₁, Vrr.update]
  have keep : ∀ key x, key ∉ appendKeys → Bound key (.map E) x → Bound key v₁ x :=
    fun key x hk h => keeps₁ key hk x h
  have logAbs₁ : LogAbs 1 (L ++ [entry]) ps₁.log := LogAbs.append logAbs (by rw [Nat.add_comm]; exact ⟨entryAbs, trivial⟩)
  have abs₁ : Abs v₁ ps₁ :=
    ⟨keep _ _ (by simp [appendKeys]) abs.view, keep _ _ (by simp [appendKeys]) abs.status, abs.live,
      ⟨L ++ [entry], base₁.log, logAbs₁⟩,
      base₁.commit, keep _ _ (by simp [appendKeys]) abs.lnv, keep _ _ (by simp [appendKeys]) abs.dvc,
      op_bound base₁.op logAbs₁ (by simp), ⟨T₁, _, tb₁, base₁.log, ok₁⟩, by
        have : Vrr.committed ps₁ = Vrr.committed (s.procs p) := by
          simp only [Vrr.committed, ps₁, ps]; exact List.take_append_of_le_length C_le
        rw [this]
        exact abs.exec.transfer (fun I h => keeps₁ _ (by decide) _ h) tb tb₁ from₁⟩
  have named₁ : Named (disp (depth + 2)) ids p v₁ := named.keep keeps₁ (by simp [appendKeys])
    (by simp [appendKeys]) (by simp [appendKeys])
  have mem₁ : Mem ids p v₁ s₁ := (mem.keep keeps₁ (by simp [memKeys, appendKeys])).mono
    (by rw [same]) fun _ h => List.mem_append_left _ h
  have post₁ : PostAt A ids p (.map E) s s₁ v₁ :=
    ⟨.step step (Vrr.CmdsFrom.request step (by rw [same]) asked) .refl, by rw [same]; exact abs₁, mem₁, ⟨(FixedKeys.refl _).keep keeps₁ (by simp [appendKeys, fixedKeys]), written₁⟩,
      [], keep _ _ (by simp [appendKeys]) effects,
      SendsOk.nil _ _ _⟩
  have len₁ : ((L ++ [entry]).length : Int) = (L.length : Int) + 1 := by simp
  obtain ⟨E₁, rfl⟩ := base₁.map
  simp only [abs₁.view, base₁.op, base₁.commit, Except.pure_eq_ok, Except.ok_bind]
  refine Ret.bind (Yields.ret (broadcast_did (depth + 2) post₁ base₁ named₁ (M := M) (fun to => ?_) (by simp [s₁])))
    fun v₂ ⟨post₂, base₂, keeps₂, _, m, mabs, has₂⟩ => ?_
  · refine Or.inl ⟨ps.viewNum, cmd, ps.log.length + 1, ps.commitNum, ?_, ?_, ?_, ?_, rfl⟩
    · simp [Bound, Term.getMapKeys_map, Term.mapLookup]
    · simp [Bound, Term.getMapKeys_map, Term.mapLookup, ps₁]
    · refine ⟨client, q, op, ?_, ?_, ?_, ?_, rfl⟩ <;>
        simp [Bound, Term.getMapKeys_map, Term.mapLookup, ← hlen, ps]
    · simp [Bound, Term.getMapKeys_map, Term.mapLookup, ps₁, ps]
  obtain ⟨E₂, rfl⟩ := base₂.map
  refine (commit_prepared_post (L := L ++ [entry]) depth post₂ (named₁.keep keeps₂ (by simp [emitKeys]) (by simp [emitKeys])
    (by simp [emitKeys])) ?_ (by rw [same]; exact normal) (by rw [same]; exact primary.symm) fun g =>
    (strict g).1.step step fun _ x hx => by
      rw [same] at hx
      rcases List.mem_append.mp hx with hx | hx
      · exact (strict g).1.log p x hx
      · simp only [List.mem_singleton] at hx
        exact ⟨client, q, op, hx, (strict g).2.2⟩) |>.mono fun v ⟨post, grows, opn, kept, _⟩ =>
          ⟨post, by rw [show ((s.procs p).log.length : Int) + 1 = ((L ++ [entry]).length : Int) by
            simp [hlen]]; exact opn,
            kept _ (by simp [committedKeys]) _ (keeps₂ _ (by simp [emitKeys]) _
              (keeps₁ _ (by simp [appendKeys]) _ abs.view)),
            kept _ (by simp [committedKeys]) _ (keeps₂ _ (by simp [emitKeys]) _
              (keeps₁ _ (by simp [appendKeys]) _ abs.status)),
            m, mabs, fun x hx => (has₂ x hx).grow grows⟩
  rw [same]
  show Base _ (L ++ [entry]) _ (.integer (s.procs p).commitNum)
  rw [len₁]
  exact base₂

open Elixir.Vsr.Replica in
theorem request_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e client op q : Term} {L : List Term} {T : List (Term × Term)}
    (event : RequestEvent e client op q) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer (s.procs p).commitNum)) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (effects : Bound "effects" r .nil) (bound : Bound "client_table" r (.map T)) (table : TableOk T L)
    (C_le : (s.procs p).commitNum ≤ (s.procs p).log.length) (asked : A (.tuple #[client, q, op])) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s ∧ Begun r ∧ GoodOp op) :
    Ret G (fun v => Post A ids p r s v ∧ ((s.procs p).status = .normal → p = Vrr.primary c (s.procs p).viewNum →
      Term.mapLookup T client = none → ReqDid ids p (s.procs p) (.tuple #[client, q, op]) v))
      («request_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «request_impl/2»
  simp only [event.struct, normal_primary?_eq named abs, Except.ok_bind]
  by_cases np : (s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum
  case neg =>
    have no := decide_eq_false np
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, boolTerm, member, Except.guard_ok, Term.true, Except.pure_eq_ok, Ret_ok]
    exact ⟨⟨s, PostAt.start abs mem effects⟩, fun h1 h2 => absurd ⟨h1, h2⟩ np⟩
  have yes := decide_eq_true np
  have member : (Term.atom "true").isMember [Term.atom "false", Term.atom "nil"] = .atom "false" := by rfl
  simp only [yes, boolTerm, member, Except.guard_ok]
  split
  · rename_i h; simp at h
  simp only [event.client, bound, Except.pure_eq_ok, Except.ok_bind, Erlang.maps.«find/2»]
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have newPost : (Term.mapLookup T client = none ∨ ∃ rec res : Term,
      Term.mapLookup T client = some (.tuple #[rec, res]) ∧ Erlang.erlang.«</2» rec q = .ok Term.true) →
      Ret G (fun v => Post A ids p (.map E) s v ∧ ReqDid ids p (s.procs p) (.tuple #[client, q, op]) v)
        («process_new_request/2» (disp (depth + 2)) (.map Ev) (.map E)) := fun later =>
    new_request_post depth event named base abs mem effects np.1 np.2 (fresh table logAbs later) C_le asked strict
  have unchanged : ∀ v, Term.mapLookup T client = some v → Ret G (fun v => Post A ids p (.map E) s v ∧
      ((s.procs p).status = .normal → p = Vrr.primary c (s.procs p).viewNum →
        Term.mapLookup T client = none → ReqDid ids p (s.procs p) (.tuple #[client, q, op]) v)) (.ok (.map E)) := by
    intro v found
    simp only [Ret_ok]; exact ⟨⟨s, PostAt.start abs mem effects⟩, fun _ _ h => by simp [found] at h⟩
  cases found : Term.mapLookup T client with
  | none =>
    simp only [Except.ok_bind]
    unfold «primary_request/3»
    exact (newPost (.inl found)).mono fun _ ⟨post, did⟩ => ⟨post, fun _ _ _ => did⟩
  | some v =>
    obtain ⟨rec, res, rfl, kind⟩ := table.1 _ _ found
    simp only [Except.pure_eq_ok, Except.ok_bind]
    unfold «primary_request/3»
    have request := bound_iff.mp event.request
    simp only [Erlang.erlang.«map_get/2», request, Except.ok_bind, Except.tryWith_ok, Except.pure_eq_ok]
    rcases Erlang.erlang.«</2_trichotomy» q rec with older | same | later
    · simp only [older, Except.guard_ok]
      exact (unchanged _ found).mono fun _ h => ⟨h.1, fun _ _ e => by simp at e⟩
    · have notOlder : Erlang.erlang.«</2» q rec = .ok Term.false := by
        simp only [Erlang.erlang.«</2», Erlang.erlang.«==/2», Term.equal_eq_decide, decide_eq_true_eq] at same ⊢
        split at same
        · rename_i h; simp [h]
        · simp [Term.true, Term.false] at same
      simp only [notOlder, Term.false, Except.guard_ok]
      rcases kind with rfl | ⟨x, rfl⟩
      · simp only [request, Except.pure_eq_ok, Except.ok_bind, same, Except.guard_ok, Except.tryWith_ok]
        exact (unchanged _ found).mono fun _ h => ⟨h.1, fun _ _ e => by simp at e⟩
      · simp only [request, event.client, event.request, Except.pure_eq_ok, Except.ok_bind, same,
          Except.guard_ok, Except.tryWith_ok]
        unfold «emit_reply/4»
        simp only [abs.view, Except.pure_eq_ok, Except.ok_bind]
        -- §4: the recorded REPLY answers the recorded request at its place in the committed commands.
        obtain ⟨T', I, tb', -, -, answers⟩ := abs.exec
        obtain rfl : T' = T := by simpa using bound_unique tb' bound
        obtain ⟨⟨key, val⟩, he, sameE, h2⟩ := lookup_mem found
        simp only at sameE h2
        subst h2
        have answer := (answers key rec x he).congr sameE
        refine Yields.ret <| (emit_emits (PostAt.start abs mem effects) ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h,
          fun cl m h _ => ?_⟩).mono fun _ h => ⟨h.post, fun _ _ h => by simp at h⟩
        simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true, true_and] at h
        obtain ⟨rfl, rfl⟩ := h
        exact ⟨rec, x, by simp [Bound, Term.getMapKeys_map, Term.mapLookup],
          by simp [Bound, Term.getMapKeys_map, Term.mapLookup], answer⟩
    · obtain ⟨notOlder, notSame⟩ := lt_flip later
      simp only [notOlder, Term.false, Except.guard_ok]
      rcases kind with rfl | ⟨x, rfl⟩ <;>
        simp only [request, Except.pure_eq_ok, Except.ok_bind, notSame, Term.false, Except.guard_ok,
          Except.tryWith_ok] <;>
        exact (newPost (.inr ⟨rec, _, found, later⟩)).mono fun _ ⟨post, _⟩ =>
          ⟨post, fun _ _ h => by simp at h⟩

open Elixir.Vsr.Replica in
theorem route_request (depth : Nat) {r e client op q : Term} (event : RequestEvent e client op q) :
    «route/2» (disp (depth + 2)) e r = «request_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on REQUEST refines the model, given a client table that agrees
with the log, by steps that bring in only its command, if any. -/
theorem request_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {r e r' effs client op q : Term} {L : List Term} {C : Nat}
    (event : RequestEvent e client op q) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (effects : Bound "effects" r .nil) (C_le : C ≤ L.length)
    (asked : A (.tuple #[client, q, op]))
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    Refines A ids p [] r r' effs :=
  refines_of_route (fun s abs mem _ => by
    obtain ⟨T, Lt, bound, lb, table⟩ := abs.table
    rw [list_inj (bound_unique lb base.log)] at table
    have hC : C = (s.procs p).commitNum := by
      have := bound_unique base.commit abs.commit
      simp only [Term.integer.injEq] at this; omega
    subst hC
    obtain ⟨L', log', logAbs⟩ := abs.log
    have hL := list_inj (bound_unique base.log log')
    subst hL
    rw [route_request depth event]
    exact (request_post depth event named base abs mem effects bound table
      (by rw [← logAbs.length]; exact C_le) asked (G := False) False.elim).returns.mono fun _ h => h.1) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
