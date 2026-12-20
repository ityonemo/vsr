module

public import Refine.DidCommit

@[expose] public section

/-! What REQUEST, PREPARE and PREPARE-OK did (§5.2–§5.4): the normal
primary takes a new request and sends PREPARE to every other replica; a
normal backup at the op before takes the PREPARE and sends PREPARE-OK to the
primary; the primary takes PREPARE-OKs and commits each op that `f` backups
acknowledge. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

/-- A message on the network for `p` that is the model's `M` is an event `p`
takes, and `M` is in the model's network, for a PREPARE. -/
theorem OnNet.prepare {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {v n k : Nat} {cmd : Term} (rel : ClusterRel d ids cs s)
    (on : OnNet ids cs.net p (.prepare v cmd n k)) :
    ∃ e, Delivered ids p cs.net e ∧ PrepareEvent e v cmd n k ∧ .prepare v cmd n k ∈ s.msgs := by
  obtain ⟨m, tag, mem, tagged, struct, abs⟩ := on
  obtain ⟨M, abs', sent⟩ := rel.net _ _ mem _ tagged struct
  simp only [MsgAbs, reduceCtorEq, and_false, exists_false, false_or, or_false, exists_const,
    Vrr.Msg.prepare.injEq] at abs
  obtain ⟨v₀, cmd₀, n₀, k₀, struct₀, view₀, entry₀, commit₀, rfl, rfl, rfl, rfl⟩ := abs
  have keep := abs'
  rcases abs' with ⟨v', cmd', n', k', h, view', entry', commit', rfl⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, h, -⟩ |
      ⟨_, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩ | ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩
  case inl =>
    have hv := bound_same view' view₀
    have hk := bound_same commit' commit₀
    simp only [Term.integer.injEq] at hv hk
    obtain rfl : v' = v := by omega
    obtain rfl : k' = k := by omega
    obtain ⟨rfl, rfl⟩ := entry'.unique entry₀
    exact ⟨m, .message mem tagged struct, ⟨struct₀, view₀, entry₀, commit₀⟩, sent⟩
  all_goals have := bound_same h struct₀; simp at this

/-- A PREPARE-OK of view `v` for op `n` from `q` on the network for `p` is an
event `p` takes, a PREPARE-OK in the model's network. -/
theorem OnNet.prepareOk {d : Dispatcher} {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p q : Vrr.Replica c} {v n : Nat} (rel : ClusterRel d ids cs s)
    (on : OnNet ids cs.net p (.prepareOk v n q.val)) :
    ∃ e, Delivered ids p cs.net e ∧ PrepareOkEvent ids e v n q ∧ .prepareOk v n q.val ∈ s.msgs := by
  obtain ⟨m, tag, mem, tagged, struct, abs⟩ := on
  obtain ⟨M, abs', sent⟩ := rel.net _ _ mem _ tagged struct
  simp only [MsgAbs, reduceCtorEq, and_false, exists_false, false_or, or_false, exists_const,
    Vrr.Msg.prepareOk.injEq] at abs
  obtain ⟨v₀, n₀, q₀, struct₀, view₀, op₀, rep₀, rfl, rfl, hq₀⟩ := abs
  obtain rfl : q₀ = q := Fin.ext hq₀.symm
  refine ⟨m, .message mem tagged struct, ⟨struct₀, view₀, op₀, rep₀⟩, ?_⟩
  rcases abs' with ⟨_, _, _, _, h, -⟩ | ⟨v', n', q', h, view', op', rep', rfl⟩ | ⟨_, _, h, -⟩ |
      ⟨_, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩ | ⟨_, _, _, _, h, -⟩ | ⟨_, _, _, h, -⟩ | ⟨_, _, _, _, _, _, h, -⟩
  case inr.inl =>
    have hv := bound_same view' view₀
    have hn := bound_same op' op₀
    simp only [Term.integer.injEq] at hv hn
    obtain rfl : v' = v := by omega
    obtain rfl : n' = n := by omega
    obtain rfl := (rel.holds p).named.inj (bound_same rep' rep₀)
    exact sent
  all_goals have := bound_same h struct₀; simp at this


/-- A REQUEST whose operation `Vsr.LawKv` executes is a clean event. -/
theorem clean_request {e client op q : Term} (event : RequestEvent e client op q) (goodOp : GoodOp op) :
    Clean e :=
  ⟨fun _ op' _ ev' => by obtain rfl := bound_same ev'.operation event.operation; exact goodOp,
    fun h => absurd (bound_same h event.struct) (by simp)⟩

theorem holds_commit {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {s : Vrr.Sys c Term} {K : Nat} (holds : Holds d ids p r s) (h : Bound "commit_number" r (.integer K)) :
    (s.procs p).commitNum = K := by
  have := bound_same holds.abs.commit h
  simp only [Term.integer.injEq] at this
  omega

theorem holds_op {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {s : Vrr.Sys c Term} {n : Nat} (holds : Holds d ids p r s) (h : Bound "op_number" r (.integer n)) :
    (s.procs p).log.length = n := by
  have := bound_same holds.abs.op h
  simp only [Term.integer.injEq] at this
  omega

/-- The normal primary takes a REQUEST from a client it has no record of
(§5.2): its op-number is one past its log, and PREPARE of the request's
command at that op is on the network for every other replica. -/
theorem take_request (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {e client op q : Term} (live : LiveRel depth ids cs s)
    (event : RequestEvent e client op q) (goodOp : GoodOp op)
    (np : (s.procs p).status = .normal ∧ p = Vrr.primary c (s.procs p).viewNum)
    (fresh : ∀ T, Bound "client_table" (cs.reps p) (.map T) → Term.mapLookup T client = none) :
    ∃ r' E, Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        (s'.procs p).log.length = (s.procs p).log.length + 1 ∧ (s'.procs p).viewNum = (s.procs p).viewNum ∧
        (s'.procs p).status = .normal ∧
        ∀ x, x ≠ p → OnNet ids (afterStep cs p r' E).net x
          (.prepare (s.procs p).viewNum (.tuple #[client, q, op]) ((s.procs p).log.length + 1) (s.procs p).commitNum) := by
  have holds := live.rel.holds p
  have reach := live.rel.reach
  obtain ⟨L, C, base⟩ := holds.base
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  obtain ⟨T, Lt, bound, lb, table⟩ := holds.abs.table
  rw [list_inj (bound_unique lb base.log)] at table
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  have clean : Clean e := clean_request event goodOp
  have route := (request_post (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects bound
    table (inv.commit_le p) ⟨client, op, q, event, rfl⟩ (G := True)
    fun _ => ⟨live.good, ⟨⟨_, base.log⟩, holds.write⟩, goodOp⟩).yields trivial
  rw [← route_request depth event] at route
  obtain ⟨r', E, stepped, s', live', steps, v, did, carry, emitted⟩ :=
    take_did depth live (.request event) clean (route.mono fun _ h => ⟨h.1, h.2⟩)
  obtain ⟨opn, vw, st, m, mabs, has⟩ := did np.1 np.2 (fresh T bound)
  have holds' : Holds (disp (depth + 2)) ids p r' s' := by
    simpa [afterStep, Vrr.update] using live'.rel.holds p
  exact ⟨r', E, stepped, s', live', (steps.frame reach).2, holds_op holds' (carry _ (by decide) (by decide) _ opn),
    holds_view holds' (carry _ (by decide) (by decide) _ vw),
    by rw [← np.1]; exact holds_status holds' (carry _ (by decide) (by decide) _ st),
    fun x hx => OnNet.of_effect (emitted _ (has x hx)) (mabs _)⟩

/-- A normal backup in view `v` takes the PREPARE of `v` at the op after its
log (§5.3): it stays normal in `v`, its op-number is that op, and PREPARE-OK for
it is on the network for the primary. -/
theorem take_prepare (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p : Vrr.Replica c} {v n k : Nat} {cmd : Term} (live : LiveRel depth ids cs s)
    (on : OnNet ids cs.net p (.prepare v cmd n k)) (normal : (s.procs p).status = .normal)
    (view : (s.procs p).viewNum = v) (backup : p ≠ Vrr.primary c v) (next : n = (s.procs p).log.length + 1) :
    ∃ e r' E, Clean e ∧ Delivered ids p cs.net e ∧
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        (s'.procs p).log.length = n ∧ (s'.procs p).viewNum = v ∧ (s'.procs p).status = .normal ∧
        OnNet ids (afterStep cs p r' E).net (Vrr.primary c v) (.prepareOk v n p.val) := by
  have holds := live.rel.holds p
  have reach := live.rel.reach
  obtain ⟨e, delivered, event, sent⟩ := on.prepare live.rel
  obtain ⟨L, C, base⟩ := holds.base
  obtain ⟨VL, inv⟩ := Vrr.reachable_inv reach
  obtain ⟨-, -, -, -, lt, -⟩ := inv.msg_inv _ sent
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  obtain ⟨L', log', logAbs⟩ := holds.abs.log
  have hL := list_inj (bound_unique base.log log')
  subst hL
  have route := (prepare_post (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects sent
    (Nat.le_of_lt lt) (inv.commit_le p) (G := True) fun _ => ⟨live.good, ⟨_, base.log⟩, holds.write⟩).yields trivial
  rw [← route_prepare depth event] at route
  have clean : Clean e := clean_of_struct event.struct (by decide) (by decide)
  obtain ⟨r', E, stepped, s', live', steps, w, did, carry, emitted⟩ :=
    take_did depth live delivered clean
      (route.mono fun _ h => ⟨h.1, h.2⟩)
  obtain ⟨opn, vw, st, m, mabs, has⟩ := did normal view.symm backup next
  have holds' : Holds (disp (depth + 2)) ids p r' s' := by
    simpa [afterStep, Vrr.update] using live'.rel.holds p
  exact ⟨e, r', E, clean, delivered, stepped, s', live', (steps.frame reach).2,
    holds_op holds' (carry _ (by decide) (by decide) _ opn), holds_view holds' (carry _ (by decide) (by decide) _ vw),
    holds_status holds' (carry _ (by decide) (by decide) _ st), OnNet.of_effect (emitted _ has) mabs⟩

theorem OkDid.carry {ids : Vrr.Replica c → Term} {q : Vrr.Replica c} {n len : Nat} {r v r' : Term}
    (did : OkDid ids q n len r v) (carry : Carry v r') :
    ∃ O', Bound "prepare_oks" r' (.map O') ∧
      (∀ O, Bound "prepare_oks" r (.map O) → ∀ x a, Term.mapLookup O (ids x) = some (.integer a) →
        ∃ b, a ≤ b ∧ Term.mapLookup O' (ids x) = some (.integer b)) ∧
      (∃ b, n ≤ b ∧ Term.mapLookup O' (ids q) = some (.integer b)) ∧
      ∀ m, Acked ids O' m → m ≤ len → ∃ K : Nat, m ≤ K ∧ Bound "commit_number" r' (.integer K) := by
  obtain ⟨-, O', oks, grew, has, done⟩ := did
  exact ⟨O', carry _ (by decide) (by decide) _ oks, grew, has, fun m ack hm => by
    obtain ⟨K, le, commit⟩ := done m ack hm
    exact ⟨K, le, carry _ (by decide) (by decide) _ commit⟩⟩

/-- The normal primary of view `v` takes a PREPARE-OK of `v` for op `n` from a
backup `q` (§5.4): it remembers `q`'s acknowledgement at `n` or above, forgets
none, and has committed every op that `f` backups acknowledge within its log. -/
theorem take_prepare_ok (depth : Nat) {ids : Vrr.Replica c → Term} {cs : Cluster c} {s : Vrr.Sys c Term}
    {p q : Vrr.Replica c} {v n : Nat} (live : LiveRel depth ids cs s)
    (on : OnNet ids cs.net p (.prepareOk v n q.val)) (normal : (s.procs p).status = .normal)
    (view : (s.procs p).viewNum = v) (pr : p = Vrr.primary c v) (ne : q ≠ p) :
    ∃ e r' E, Clean e ∧ Delivered ids p cs.net e ∧
      Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) (cs.reps p) e = .ok (.tuple #[r', Term.list E]) ∧
      ∃ s', LiveRel depth ids (afterStep cs p r' E) s' ∧ (∀ x, x ≠ p → s'.procs x = s.procs x) ∧
        (s'.procs p).viewNum = v ∧ (s'.procs p).status = .normal ∧
        (s'.procs p).log.length = (s.procs p).log.length ∧
        ∃ O', Bound "prepare_oks" r' (.map O') ∧
          (∀ O, Bound "prepare_oks" (cs.reps p) (.map O) → ∀ x a, Term.mapLookup O (ids x) = some (.integer a) →
            ∃ b, a ≤ b ∧ Term.mapLookup O' (ids x) = some (.integer b)) ∧
          (∃ b, n ≤ b ∧ Term.mapLookup O' (ids q) = some (.integer b)) ∧
          ∀ m, Acked ids O' m → m ≤ (s.procs p).log.length →
            ∃ K : Nat, m ≤ K ∧ Bound "commit_number" r' (.integer K) := by
  have holds := live.rel.holds p
  have reach := live.rel.reach
  obtain ⟨e, delivered, event, sent⟩ := on.prepareOk live.rel
  obtain ⟨L, C, base⟩ := holds.base
  have hC : C = (s.procs p).commitNum := by
    have := bound_unique base.commit holds.abs.commit
    simp only [Term.integer.injEq] at this; omega
  subst hC
  have route := (prepare_ok_post (A := Asked e) depth event holds.named base holds.abs holds.mem holds.effects sent
    (G := True) fun _ => live.good).yields trivial
  rw [← route_prepare_ok depth event] at route
  have clean : Clean e := clean_of_struct event.struct (by decide) (by decide)
  obtain ⟨r', E, stepped, s', live', steps, w, did, carry, -⟩ :=
    take_did depth live delivered clean
      (route.mono fun _ h => ⟨h.1, h.2⟩)
  have did' := did normal view.symm pr ne
  have keeps := did'.1
  have holds' : Holds (disp (depth + 2)) ids p r' s' := by
    simpa [afterStep, Vrr.update] using live'.rel.holds p
  have kept : ∀ key, key ∉ "prepare_oks" :: "effects" :: committedKeys → key ≠ "log_write" → ∀ x,
      Bound key (cs.reps p) x → Bound key r' x := fun key hk hw x h =>
    carry key (fun e => hk (by simp [e])) hw x (keeps key hk x h)
  refine ⟨e, r', E, clean, delivered, stepped, s', live', (steps.frame reach).2,
    holds_view holds' (by rw [← view]; exact kept _ (by simp [committedKeys]) (by decide) _ holds.abs.view),
    holds_status holds' (by rw [← normal]; exact kept _ (by simp [committedKeys]) (by decide) _ holds.abs.status),
    holds_op holds' (kept _ (by simp [committedKeys]) (by decide) _ holds.abs.op), did'.carry carry⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
