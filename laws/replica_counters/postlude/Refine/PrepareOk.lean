module

public import Refine.Quorum

@[expose] public section

/-! A step on PREPARE-OK refines the model: the primary records the backup's
acknowledgement, and once `f` backups have prepared an op it commits up to it
(`commitOps`) and sends COMMIT (`sendCommit`) (§5.4). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

theorem lookup_mem {O : List (Term × Term)} {key v : Term} (found : Term.mapLookup O key = some v) :
    ∃ e ∈ O, Term.compareExact (Term.fuel key e.1) key e.1 = .eq ∧ e.2 = v := by
  simp only [Term.mapLookup, Option.map_eq_some_iff] at found
  obtain ⟨e, hfind, rfl⟩ := found
  refine ⟨e, List.mem_of_find?_eq_some hfind, ?_, rfl⟩
  have := List.find?_some hfind
  simpa [Term.equalExact_eq_decide] using this

theorem mem_mapPut {k v : Term} : ∀ {O : List (Term × Term)} {kv : Term × Term},
    kv ∈ Term.mapPut k v O → kv ∈ O ∨ (kv.2 = v ∧ Term.compareExact (Term.fuel k kv.1) k kv.1 = .eq ∧
      (kv.1 = k ∨ ∃ e ∈ O, e.1 = kv.1))
  | [], kv, h => by
    simp only [Term.mapPut, List.mem_singleton] at h
    subst h; exact .inr ⟨rfl, Term.compareExact_self _, .inl rfl⟩
  | e :: O, kv, h => by
    by_cases hit : Term.compareExact (Term.fuel k e.1) k e.1 = .eq
    · rw [Term.mapPut_cons_same hit] at h
      rcases List.mem_cons.mp h with rfl | h
      · exact .inr ⟨rfl, hit, .inr ⟨e, List.mem_cons_self, rfl⟩⟩
      · exact .inl (List.mem_cons_of_mem _ h)
    · rw [Term.mapPut_cons_other hit] at h
      rcases List.mem_cons.mp h with rfl | h
      · exact .inl List.mem_cons_self
      · rcases mem_mapPut h with h | h
        · exact .inl (List.mem_cons_of_mem _ h)
        · obtain ⟨h1, h2, h3⟩ := h
          refine .inr ⟨h1, h2, ?_⟩
          rcases h3 with h3 | ⟨e', he', h3⟩
          · exact .inl h3
          · exact .inr ⟨e', List.mem_cons_of_mem _ he', h3⟩

theorem ids_of_exact {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) {q q' : Vrr.Replica c}
    (same : Term.compareExact (Term.fuel (ids q) (ids q')) (ids q) (ids q') = .eq) : q = q' := by
  have exact := named.exact q q'
  simp only [Erlang.erlang.«=:=/2», Term.equalExact_eq_decide, same, decide_true, ite_true,
    Except.ok.injEq] at exact
  by_cases ne : q = q'
  · exact ne
  · simp [ne, boolTerm, Term.true, Term.false] at exact

/-- Remembering the acknowledgements `O'` of the view. -/
theorem PostAt.put_oks {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s s' : Vrr.Sys c Term}
    {E : List (Term × Term)} (post : PostAt ids p s s' (.map E)) {O' : List (Term × Term)}
    (acked : ∀ kv ∈ O', ∃ (q : Vrr.Replica c) (n : Nat),
      kv = (ids q, .integer n) ∧ q ≠ p ∧ .prepareOk (s'.procs p).viewNum n q.val ∈ s'.msgs) :
    PostAt ids p s s' (.map (Term.mapPut (.atom "prepare_oks") (.map O') E)) := by
  obtain ⟨steps, abs, ⟨⟨Q, svcs, nodup, sent⟩, -, ⟨D, dvcs, held⟩⟩, L, effects, ok⟩ := post
  exact ⟨steps, abs.put _, ⟨⟨Q, svcs.put (by decide), nodup, sent⟩, ⟨O', Bound.put_same, acked⟩,
    ⟨D, dvcs.put (by decide), held⟩⟩, L, effects.put (by decide), ok⟩

open Elixir.Vsr.Replica in
/-- Recording a PREPARE-OK for op `n` from backup `q` (§5.4). -/
theorem record_ok_post {d : Dispatcher} {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {E : List (Term × Term)} {L : List Term} {C : Term}
    (post : PostAt ids p s s' (.map E)) (named : Named d ids p (.map E)) (base : Base (.map E) L L.length C)
    {e : Term} {n : Nat} (replica : Bound "replica" e (ids q)) (opn : Bound "op_number" e (.integer n))
    (ne : q ≠ p) (sent : .prepareOk (s'.procs p).viewNum n q.val ∈ s'.msgs) :
    Returns (fun v => PostAt ids p s s' v ∧ Named d ids p v ∧ Base v L L.length C)
      («record_prepare_ok/2» (.map E) e) := by
  obtain ⟨O, oks, acked⟩ := post.2.2.1.oks
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons replica
  -- The acknowledged op after this one: the larger of `n` and any remembered one.
  have get : ∃ a : Nat, (∀ k : Term → Except Exception Term, (do
        let g ← Elixir.Map.«get/3» (.map O) (ids q) (.integer 0)
        let m ← Erlang.erlang.«max/2» g (.integer n)
        k m) = k (.integer a)) ∧
      .prepareOk (s'.procs p).viewNum a q.val ∈ s'.msgs := by
    unfold Elixir.Map.«get/3»
    simp only [Term.getMapKeys_single]
    cases found : Term.mapLookup O (ids q) with
    | none =>
      refine ⟨n, fun k => ?_, sent⟩
      simp [Erlang.erlang.«max/2_integers»]
    | some v =>
      obtain ⟨e', he', same, rfl⟩ := lookup_mem found
      obtain ⟨q', n', rfl, -, sent'⟩ := acked e' he'
      have := ids_of_exact named same
      subst this
      refine ⟨max n' n, fun k => ?_, ?_⟩
      · simp only [Option.toList, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«max/2_integers»]
        congr 2; omega
      · rcases Nat.le_total n' n with h | h
        · rw [Nat.max_eq_right h]; exact sent
        · rw [Nat.max_eq_left h]; exact sent'
  obtain ⟨a, hget, sent_a⟩ := get
  unfold «record_prepare_ok/2»
  simp only [oks, replica, opn, Except.pure_eq_ok, Except.ok_bind]
  rw [hget]
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, Erlang.maps.«put/3», Except.ok_bind]
  refine update_returns ⟨post.put_oks fun kv hkv => ?_, named.put _, base.put⟩
  rcases mem_mapPut hkv with h | ⟨h2, same, h1⟩
  · exact acked kv h
  · obtain ⟨k, v⟩ := kv
    simp only at h2 same h1
    subst h2
    refine ⟨q, a, ?_, ne, sent_a⟩
    rcases h1 with rfl | ⟨e', he', rfl⟩
    · rfl
    · obtain ⟨q', n', rfl, -⟩ := acked e' he'
      rw [ids_of_exact named same]

open Elixir.Vsr.Replica in
/-- With `f` backups' PREPARE-OKs covering an op past the commit-number, the
primary commits up to it (`commitOps`) and sends COMMIT (`sendCommit`) (§5.4). -/
theorem commit_prepared_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {E : List (Term × Term)} {L : List Term}
    (post : PostAt ids p s s' (.map E)) (named : Named (disp (depth + 2)) ids p (.map E))
    (base : Base (.map E) L L.length (.integer (s'.procs p).commitNum))
    (normal : (s'.procs p).status = .normal) (primary : Vrr.primary c (s'.procs p).viewNum = p) :
    Returns (Post ids p s) («commit_prepared/1» (disp (depth + 2)) (.map E)) := by
  obtain ⟨steps, abs, mem, X₀, effects₀, sends₀⟩ := post
  obtain ⟨O, oks, acked⟩ := mem.oks
  obtain ⟨L', log', logAbs⟩ := abs.log
  have hL : L = L' := list_inj (bound_unique base.log log')
  subst hL
  have hlen := logAbs.length
  unfold «commit_prepared/1»
  have fdiv : Erlang.erlang.«div/2» (.integer ((c.n : Int) - 1)) (.integer 2) = .ok (.integer c.f) := by
    have n_eq : (c.n : Int) = 2 * c.f + 1 := by simp [Vrr.Config.n]
    rw [Erlang.erlang.«div/2_nonneg» _ _ (by omega) (by decide)]
    congr 2; omega
  simp only [named.size, abs.commit, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«-/2_integers», fdiv]
  refine Returns.bind (prepared_by_quorum _ named base oks acked) fun t ⟨K, ht, le, quorum⟩ => ?_
  subst ht
  simp only [Erlang.erlang.«>/2_integers»]
  by_cases more : (s'.procs p).commitNum < K
  · have : ((s'.procs p).commitNum : Int) < K := by omega
    simp only [this, ↓reduceIte, Term.true, Except.ok_bind]
    have quorum : c.f ≤ Vrr.card (Vrr.ackers s' (s'.procs p).viewNum K p.val) := by
      rcases quorum with h | h
      · omega
      · exact h
    unfold «apply_committed_operations/2»
    refine Returns.bind (apply_committed_any depth base K (by omega)) fun v₁ ⟨base₁, quiet₁⟩ => ?_
    let ps₁ : Vrr.ProcState Term := { s'.procs p with commitNum := K }
    let s₁ : Vrr.Sys c Term := ⟨Vrr.update s'.procs p ps₁, s'.msgs⟩
    have step₁ : Vrr.Step p s' s₁ :=
      Or.inr <| Or.inr <| Or.inl ⟨normal, primary, K, more, by omega, quorum, rfl, rfl⟩
    have same₁ : s₁.procs p = ps₁ := by simp [s₁, Vrr.update]
    let s₂ : Vrr.Sys c Term := ⟨s₁.procs, s₁.msgs ++ [.commit (s'.procs p).viewNum K]⟩
    have step₂ : Vrr.Step p s₁ s₂ :=
      Or.inr <| Or.inl ⟨by rw [same₁]; exact normal, by simp [Vrr.isPrimary, same₁, ps₁, primary],
        rfl, by simp [s₂, same₁, ps₁]⟩
    have same₂ : s₂.procs p = ps₁ := same₁
    have keep : ∀ key x, key ∉ "effects" :: committedKeys → Bound key (.map E) x → Bound key v₁ x :=
      fun key x hk h => quiet₁.1 key hk x h
    have abs₁ : Abs v₁ ps₁ :=
      ⟨keep _ _ (by simp [committedKeys]) abs.view, keep _ _ (by simp [committedKeys]) abs.status, abs.live,
        ⟨L, base₁.log, logAbs⟩, base₁.commit, fun h => by simp [ps₁, normal] at h,
        fun h => by simp [ps₁, normal] at h⟩
    have named₁ : Named (disp (depth + 2)) ids p v₁ := named.keep quiet₁.1
    have mem₁ : Mem ids p v₁ s₂ := (mem.keep quiet₁.1).mono (by rw [same₂]) fun _ h => List.mem_append_left _ h
    obtain ⟨X, effects₁, quietX⟩ := quiet₁.2 _ effects₀
    have post₂ : PostAt ids p s s₂ v₁ :=
      ⟨Steps.snoc (Steps.snoc steps step₁) step₂, by rw [same₂]; exact abs₁, mem₁, _, effects₁,
        (sends₀.mono fun _ h => List.mem_append_left _ h).quiet quietX⟩
    obtain ⟨E₁, rfl⟩ := base₁.map
    simp only [abs₁.view, Except.pure_eq_ok, Except.ok_bind]
    refine (broadcast_post (depth + 2) post₂ base₁ (M := .commit (s'.procs p).viewNum K) (fun to => ?_)
      (by simp [s₂])).mono fun _ h => h.post
    refine Or.inr (Or.inr (Or.inl ⟨_, _, ?_, ?_, ?_, rfl⟩)) <;>
      simp [Bound, Term.getMapKeys_map, Term.mapLookup, ps₁]
  · have : ¬ ((s'.procs p).commitNum : Int) < K := by omega
    simp only [this, ↓reduceIte, Term.false, Except.ok_bind, Except.pure_eq_ok, Returns_ok]
    exact ⟨s', steps, abs, mem, X₀, effects₀, sends₀⟩

theorem ne_ids {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) (q q' : Vrr.Replica c) :
    Erlang.erlang.«/=/2» (ids q) (ids q') = .ok (boolTerm (decide (q ≠ q'))) := by
  have distinct := named.distinct q q'
  simp only [Erlang.erlang.«==/2», Except.ok.injEq] at distinct
  simp only [Erlang.erlang.«/=/2»]
  by_cases same : q = q'
  · simp only [same, decide_true, boolTerm] at distinct
    simp only [same, ne_eq, not_true_eq_false, decide_false, boolTerm]
    split at distinct
    · rename_i h; rw [if_pos h]; rfl
    · simp [Term.false, Term.true] at distinct
  · simp only [same, decide_false, boolTerm] at distinct
    simp only [ne_eq, same, not_false_eq_true, decide_true, boolTerm]
    split at distinct
    · simp [Term.false, Term.true] at distinct
    · rename_i h; rw [if_neg h]; rfl

/-- The event PREPARE-OK `v, n` from `q`. -/
structure PrepareOkEvent (ids : Vrr.Replica c → Term) (e : Term) (v n : Nat) (q : Vrr.Replica c) : Prop where
  struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.PrepareOk")
  view : Bound "view" e (.integer v)
  op : Bound "op_number" e (.integer n)
  replica : Bound "replica" e (ids q)

open Elixir.Vsr.Replica in
theorem prepare_ok_post (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {v n : Nat} {L : List Term}
    (event : PrepareOkEvent ids e v n q) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer (s.procs p).commitNum)) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (effects : Bound "effects" r .nil) (sent : .prepareOk v n q.val ∈ s.msgs) :
    Returns (Post ids p s) («prepare_ok_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «prepare_ok_impl/2»
  simp only [event.struct, event.view, event.replica, normal_message_view_eq abs, Except.pure_eq_ok,
    Except.ok_bind]
  unfold nmv
  by_cases normal : (s.procs p).status = .normal
  case neg =>
    simp only [normal, ne_eq, not_false_eq_true, ↓reduceIte, Returns_ok]
    exact ⟨s, PostAt.start abs mem effects⟩
  by_cases old : v < (s.procs p).viewNum
  · simp only [normal, old, ne_eq, not_true_eq_false, ↓reduceIte, Returns_ok]
    exact ⟨s, PostAt.start abs mem effects⟩
  by_cases later : (s.procs p).viewNum < v
  · simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, Except.ok_bind]
    exact later_post depth named abs mem effects normal later sent rfl
  have current : v = (s.procs p).viewNum := by omega
  subst current
  simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, primary?_eq named abs, named.self,
    ne_ids named, Except.ok_bind]
  by_cases go : p = Vrr.primary c (s.procs p).viewNum ∧ q ≠ p
  · simp only [decide_eq_true go.1, decide_eq_true go.2, boolTerm, Except.andAlso_true, Except.ok_bind]
    refine Returns.bind (record_ok_post (PostAt.start abs mem effects) named base event.replica event.op go.2 sent)
      fun v₁ ⟨post₁, named₁, base₁⟩ => ?_
    obtain ⟨E₁, rfl⟩ := base₁.map
    exact commit_prepared_post depth post₁ named₁ base₁ normal go.1.symm
  · have no : Except.andAlso (Except.ok (boolTerm (decide (p = Vrr.primary c (s.procs p).viewNum))))
        (Except.ok (boolTerm (decide ¬q = p))) true = .ok (.atom "false") := by
      by_cases h1 : p = Vrr.primary c (s.procs p).viewNum
      · have h2 : q = p := Classical.byContradiction fun h2 => go ⟨h1, h2⟩
        rw [decide_eq_true h1, decide_eq_false (show ¬¬q = p from fun h => h h2)]; rfl
      · rw [decide_eq_false h1]; rfl
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, member, Except.ok_bind, Except.guard_ok, Term.true, Returns_ok]
    exact ⟨s, PostAt.start abs mem effects⟩

open Elixir.Vsr.Replica in
theorem route_prepare_ok (depth : Nat) {ids : Vrr.Replica c → Term} {r e : Term} {v n : Nat}
    {q : Vrr.Replica c} (event : PrepareOkEvent ids e v n q) :
    «route/2» (disp (depth + 2)) e r = «prepare_ok_impl/2» (disp (depth + 2)) e r := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «route/2»
  simp only [event.struct]

/-- A step on PREPARE-OK `v, n` from `q` refines the model, given that message
is on the network. -/
theorem prepare_ok_refines (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {r e r' effs : Term} {v n : Nat} {L : List Term} {C : Nat}
    (event : PrepareOkEvent ids e v n q) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer C)) (effects : Bound "effects" r .nil)
    (stepped : Elixir.Vsr.Replica.«step/2» (disp (depth + 2)) r e = .ok (.tuple #[r', effs])) :
    Refines ids p [.prepareOk v n q.val] r r' effs :=
  refines_of_route (fun s abs mem known => by
    have hC : C = (s.procs p).commitNum := by
      have := bound_unique base.commit abs.commit
      simp only [Term.integer.injEq] at this; omega
    subst hC
    rw [route_prepare_ok depth event]
    exact prepare_ok_post depth event named base abs mem effects (known _ (by simp))) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
