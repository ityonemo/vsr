module

public import Refine.Quorum

@[expose] public section

/-! A step on PREPARE-OK refines the model: the primary records the backup's
acknowledgement, and once `f` backups have prepared an op it commits up to it
(`commitOps`) and sends COMMIT (`sendCommit`) (§5.4). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config} {A : Term → Prop} {r₀ : Term}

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
    {E : List (Term × Term)} (post : PostAt A ids p r₀ s s' (.map E)) {O' : List (Term × Term)}
    (acked : ∀ kv ∈ O', ∃ (q : Vrr.Replica c) (n : Nat),
      kv = (ids q, .integer n) ∧ q ≠ p ∧ .prepareOk (s'.procs p).viewNum n q.val ∈ s'.msgs) :
    PostAt A ids p r₀ s s' (.map (Term.mapPut (.atom "prepare_oks") (.map O') E)) := by
  obtain ⟨steps, abs, ⟨⟨Q, svcs, nodup, sent⟩, -, ⟨D, dvcs, held⟩⟩, fixed, L, effects, ok⟩ := post
  exact ⟨steps, abs.put _, ⟨⟨Q, svcs.put (by decide), nodup, sent⟩, ⟨O', Bound.put_same, acked⟩,
    ⟨D, dvcs.put (by decide), held⟩⟩, fixed.put _, L, effects.put (by decide), ok⟩

open Elixir.Vsr.Replica in
/-- Recording a PREPARE-OK for op `n` from backup `q` (§5.4). -/
theorem record_ok_post {d : Dispatcher} {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {E : List (Term × Term)} {L : List Term} {C : Term}
    (post : PostAt A ids p r₀ s s' (.map E)) (named : Named d ids p (.map E)) (base : Base (.map E) L L.length C)
    {e : Term} {n : Nat} (replica : Bound "replica" e (ids q)) (opn : Bound "op_number" e (.integer n))
    (ne : q ≠ p) (sent : .prepareOk (s'.procs p).viewNum n q.val ∈ s'.msgs) :
    Yields (fun v => PostAt A ids p r₀ s s' v ∧ Named d ids p v ∧ Base v L L.length C)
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
  refine yields_update ⟨_, oks⟩ ⟨post.put_oks fun kv hkv => ?_, named.put _, base.put⟩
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
/-- What recording a PREPARE-OK for op `n` from `q` did (§5.4): `q`'s
acknowledgement is at least `n`, and no other shrinks. -/
theorem record_ok_did {d : Dispatcher} {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c}
    {E O : List (Term × Term)} (named : Named d ids p (.map E)) (oks : Bound "prepare_oks" (.map E) (.map O))
    (ints : ∀ kv ∈ O, ∃ (x : Vrr.Replica c) (a : Nat), kv = (ids x, .integer a))
    {e : Term} {n : Nat} (replica : Bound "replica" e (ids q)) (opn : Bound "op_number" e (.integer n)) :
    Returns (fun v => Keeps ["prepare_oks"] (.map E) v ∧ ∃ O', Bound "prepare_oks" v (.map O') ∧
      (∀ x a, Term.mapLookup O (ids x) = some (.integer a) →
        ∃ b, a ≤ b ∧ Term.mapLookup O' (ids x) = some (.integer b)) ∧
      ∃ b, n ≤ b ∧ Term.mapLookup O' (ids q) = some (.integer b))
      («record_prepare_ok/2» (.map E) e) := by
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons replica
  have get : ∃ a : Nat, (∀ k : Term → Except Exception Term, (do
        let g ← Elixir.Map.«get/3» (.map O) (ids q) (.integer 0)
        let m ← Erlang.erlang.«max/2» g (.integer n)
        k m) = k (.integer a)) ∧ n ≤ a ∧
      ∀ old, Term.mapLookup O (ids q) = some (.integer old) → old ≤ a := by
    unfold Elixir.Map.«get/3»
    simp only [Term.getMapKeys_single]
    cases found : Term.mapLookup O (ids q) with
    | none =>
      refine ⟨n, fun k => ?_, Nat.le_refl _, fun _ h => by simp at h⟩
      simp [Erlang.erlang.«max/2_integers»]
    | some v =>
      obtain ⟨e', he', same, rfl⟩ := lookup_mem found
      obtain ⟨x, n', rfl⟩ := ints e' he'
      refine ⟨max n' n, fun k => ?_, Nat.le_max_right _ _, fun old h => ?_⟩
      · simp only [Option.toList, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«max/2_integers»]
        congr 2; omega
      · simp only [Option.some.injEq, Term.integer.injEq] at h
        omega
  obtain ⟨a, hget, na, old⟩ := get
  unfold «record_prepare_ok/2»
  simp only [oks, replica, opn, Except.pure_eq_ok, Except.ok_bind]
  rw [hget]
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, Erlang.maps.«put/3», Except.ok_bind]
  refine (yields_update ⟨_, oks⟩ ⟨fun k hk y h => h.put fun eq => hk (by simp [← eq]), _, Bound.put_same,
    fun x a' found => ?_, a, na, ?_⟩).returns
  · rw [Term.mapLookup_mapPut]
    split
    · rename_i same
      obtain rfl := ids_of_exact named same
      exact ⟨a, old a' found, rfl⟩
    · exact ⟨a', by omega, found⟩
  · rw [Term.mapLookup_mapPut, if_pos (Term.compareExact_self _)]

/-- When `f` of the terms of `l` are at least `m`, so is the `f`-th largest. -/
theorem desc_lower {l : List Term} {m : Term} {f : Nat} (one : 1 ≤ f)
    (count : f ≤ (l.filter fun x => Term.sortLE m x).length) :
    ∃ x rest, (Term.sort l).reverse.drop (f - 1) = x :: rest ∧ Term.sortLE m x = true := by
  have desc : (Term.sort l).reverse.Pairwise fun a b => Term.sortLE b a = true :=
    List.pairwise_reverse.mpr (Term.ascending_sort l)
  have perm : ((Term.sort l).reverse).Perm l := (List.reverse_perm _).trans (Term.sort_perm l)
  rw [← (perm.filter fun x => Term.sortLE m x).length_eq] at count
  have split := List.take_append_drop (f - 1) (Term.sort l).reverse
  generalize hD : (Term.sort l).reverse.drop (f - 1) = D at split
  rw [← split, List.filter_append, List.length_append] at count
  have small : (((Term.sort l).reverse.take (f - 1)).filter fun x => Term.sortLE m x).length ≤ f - 1 :=
    Nat.le_trans (List.length_filter_le _ _) (by rw [List.length_take]; exact Nat.min_le_left _ _)
  match D, hD with
  | [], _ => simp at count; omega
  | x :: rest, hD =>
    refine ⟨x, rest, rfl, Classical.byContradiction fun above => ?_⟩
    have descD : (x :: rest).Pairwise fun a b => Term.sortLE b a = true := by
      rw [← hD]; exact desc.sublist (List.drop_sublist _ _)
    have none : ((x :: rest).filter fun y => Term.sortLE m y) = [] := by
      refine List.filter_eq_nil_iff.mpr fun y hy my => above ?_
      rcases List.mem_cons.mp hy with rfl | hy
      · exact my
      · exact Term.sortLE_trans _ _ _ my ((List.pairwise_cons.mp descD).1 y hy)
    rw [none] at count
    simp at count
    omega

/-- `f` backups have acknowledged op `m` (§5.4): PREPARE-OKs at or above it
from each are in the map `O`. -/
def Acked (ids : Vrr.Replica c → Term) (O : List (Term × Term)) (m : Nat) : Prop :=
  ∃ Q : List (Vrr.Replica c), Q.Nodup ∧ c.f ≤ Q.length ∧
    ∀ q ∈ Q, ∃ n, m ≤ n ∧ Term.mapLookup O (ids q) = some (.integer n)

theorem acked_count {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {s : Vrr.Sys c Term} (named : Named d ids p r) {O : List (Term × Term)}
    (oks : ∀ kv ∈ O, ∃ (q : Vrr.Replica c) (n : Nat),
      kv = (ids q, .integer n) ∧ q ≠ p ∧ .prepareOk (s.procs p).viewNum n q.val ∈ s.msgs)
    {m : Nat} (acked : Acked ids O m) :
    c.f ≤ (((Term.mapEntries O).map Prod.snd).filter fun x => Term.sortLE (.integer m) x).length := by
  obtain ⟨Q, nodup, len, has⟩ := acked
  rw [List.filter_map, List.length_map]
  let F := (Term.mapEntries O).filter ((fun x => Term.sortLE (.integer m) x) ∘ Prod.snd)
  have keys : (F.map Prod.fst).Nodup :=
    nodup_map_pairwise (((Term.mapEntries_distinct O).sublist List.filter_sublist)) fun a _ b _ ne same => by
      rw [same] at ne; exact ne (Term.compareExact_self _)
  have := Vrr.length_le_of_nodup_subset (l := Q.map ids) (m := F.map Prod.fst)
    (List.Pairwise.map ids (fun a b ne same => ne (ids_inj named same)) nodup) keys fun x hx => by
      obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hx
      obtain ⟨n, le, found⟩ := has q hq
      rw [← Term.mapLookup_mapEntries] at found
      obtain ⟨e, he, same, val⟩ := lookup_mem found
      obtain ⟨q', n', rfl, -⟩ := oks e (Term.mem_of_mem_mapEntries he)
      obtain rfl := ids_of_exact named same
      refine List.mem_map.mpr ⟨_, List.mem_filter.mpr ⟨he, ?_⟩, rfl⟩
      simp only at val
      simp only [Function.comp, val, Term.sortLE, Term.compare_integers]
      by_cases h : (m : Int) < n
      · simp [Ord.compare, compareOfLessAndEq, h]
      · have : (m : Int) = n := by omega
        simp [Ord.compare, compareOfLessAndEq, this]
  simp only [List.length_map] at this
  exact Nat.le_trans len this

open Elixir.Vsr.Replica in
/-- With `f` backups' PREPARE-OKs at or above `m`, within the log,
`prepared_by/2` finds an op at least `m`. -/
theorem prepared_by_lower (d : Dispatcher) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r : Term} {L : List Term} {C : Term} (named : Named d ids p r)
    (base : Base r L L.length C) {O : List (Term × Term)} (bound : Bound "prepare_oks" r (.map O))
    (oks : ∀ kv ∈ O, ∃ (q : Vrr.Replica c) (n : Nat),
      kv = (ids q, .integer n) ∧ q ≠ p ∧ .prepareOk (s.procs p).viewNum n q.val ∈ s.msgs) :
    Returns (fun t => ∀ m, Acked ids O m → m ≤ L.length → ∃ K : Nat, t = .integer K ∧ m ≤ K)
      («prepared_by/2» d r (.integer c.f)) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «prepared_by/2»
  split
  · simp only [base.op, Except.pure_eq_ok, Returns_ok]
    exact fun m _ le => ⟨L.length, rfl, le⟩
  rename_i zero
  have one : 1 ≤ c.f := by
    rcases Nat.eq_zero_or_pos c.f with h | h
    · exact absurd (by rw [h]; rfl) zero
    · exact h
  simp only [bound, Erlang.maps.«values/1», sort_desc_eq, Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«-/2_integers»]
  rw [drop_eq d _ ((c.f : Int) - 1) (by omega)]
  simp only [Except.ok_bind]
  have toNat : ((c.f : Int) - 1).toNat = c.f - 1 := by omega
  rw [toNat]
  generalize hd : ((Term.sort ((Term.mapEntries O).map Prod.snd)).reverse.drop (c.f - 1)) = dropped
  match dropped, hd with
  | .nil, hd =>
    simp only [Term.list, List.foldr_nil, Except.pure_eq_ok, Returns_ok]
    intro m acked _
    obtain ⟨x, rest, h, -⟩ := desc_lower one (acked_count named oks acked)
    rw [hd] at h; simp at h
  | x :: rest, hd =>
    have mem : x ∈ (Term.mapEntries O).map Prod.snd := by
      have : x ∈ (Term.sort ((Term.mapEntries O).map Prod.snd)).reverse.drop (c.f - 1) := by
        rw [hd]; exact List.mem_cons_self
      simpa using List.mem_of_mem_drop this
    obtain ⟨kv, hkv, rfl⟩ := List.mem_map.mp mem
    obtain ⟨q, n, rfl, -⟩ := oks kv (Term.mem_of_mem_mapEntries hkv)
    simp only [Term.list, List.foldr_cons, base.op, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«min/2_integers»]
    simp only [Returns_ok]
    intro m acked le
    obtain ⟨x, rest', h, above⟩ := desc_lower one (acked_count named oks acked)
    rw [hd] at h
    simp only [List.cons.injEq] at h
    obtain ⟨rfl, -⟩ := h
    simp only [Term.sortLE, Term.compare_integers] at above
    have : (m : Int) ≤ n := by
      by_cases h : (m : Int) ≤ n
      · exact h
      · have h1 : ¬ (m : Int) < n := by omega
        have h2 : ¬ (m : Int) = n := by omega
        simp [Ord.compare, compareOfLessAndEq, h1, h2] at above
    exact ⟨min n L.length, by simp only [Term.integer.injEq]; omega, by omega⟩

open Elixir.Vsr.Replica in
/-- With `f` backups' PREPARE-OKs covering an op past the commit-number, the
primary commits up to it (`commitOps`) and sends COMMIT (`sendCommit`) (§5.4). -/
theorem commit_prepared_post (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s s' : Vrr.Sys c Term} {E : List (Term × Term)} {L : List Term}
    (post : PostAt A ids p r₀ s s' (.map E)) (named : Named (disp (depth + 2)) ids p (.map E))
    (base : Base (.map E) L L.length (.integer (s'.procs p).commitNum))
    (normal : (s'.procs p).status = .normal) (primary : Vrr.primary c (s'.procs p).viewNum = p) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s') :
    Ret G (fun v => Post A ids p r₀ s v ∧ Grows (.map E) v ∧ Bound "op_number" v (.integer L.length) ∧
      Keeps ("effects" :: committedKeys) (.map E) v ∧
      ∀ O m, Bound "prepare_oks" (.map E) (.map O) → Acked ids O m → m ≤ L.length →
        ∃ K : Nat, m ≤ K ∧ Bound "commit_number" v (.integer K))
      («commit_prepared/1» (disp (depth + 2)) (.map E)) := by
  obtain ⟨steps, abs, mem, fixed₀, X₀, effects₀, sends₀⟩ := post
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
  refine Ret.bind (Yields.ret ((prepared_by_quorum _ named base oks acked).and_returns
    (prepared_by_lower _ named base oks acked))) fun t ⟨⟨K, ht, le, quorum⟩, lower⟩ => ?_
  subst ht
  have atLeast : ∀ O' m, Bound "prepare_oks" (.map E) (.map O') → Acked ids O' m → m ≤ L.length → m ≤ K :=
    fun O' m hO ack hm => by
      obtain rfl : O' = O := by have := bound_same hO oks; simpa using this
      obtain ⟨K', same, le'⟩ := lower m ack (by omega)
      simp only [Term.integer.injEq] at same
      omega
  simp only [Erlang.erlang.«>/2_integers»]
  by_cases more : (s'.procs p).commitNum < K
  · have : ((s'.procs p).commitNum : Int) < K := by omega
    simp only [this, ↓reduceIte, Term.true, Except.ok_bind]
    have quorum : c.f ≤ Vrr.card (Vrr.ackers s' (s'.procs p).viewNum K p.val) := by
      rcases quorum with h | h
      · omega
      · exact h
    obtain ⟨T, Lt, tb, lb, okT⟩ := abs.table
    rw [list_inj (bound_unique lb base.log)] at okT
    let ps₁ : Vrr.ProcState Term := { s'.procs p with commitNum := K }
    have hmax : max (s'.procs p).commitNum K = K := by omega
    have hmax' : max ((s'.procs p).commitNum : Int) (K : Int) = K := by omega
    refine Ret.bind (apply_committed2_exec depth base logAbs tb okT abs.exec K (by omega) (strict := fun g =>
      StrictCommit.of named abs.view abs.status abs.live ((strict g).log p)))
      fun v₁ ⟨base₁, quiet₁, ⟨T₁, tb₁, ok₁⟩, exec₁⟩ => ?_
    simp only [hmax, hmax'] at base₁ quiet₁ exec₁
    replace quiet₁ : Loud (fun client m => Answers client m (Vrr.committed ps₁)) committedKeys (.map E) v₁ :=
      quiet₁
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
        ⟨L, base₁.log, logAbs⟩, base₁.commit, keep _ _ (by simp [committedKeys]) abs.lnv,
        keep _ _ (by simp [committedKeys]) abs.dvc, op_bound base₁.op logAbs rfl, ⟨T₁, _, tb₁, base₁.log, ok₁⟩,
        exec₁⟩
    have named₁ : Named (disp (depth + 2)) ids p v₁ := named.keep quiet₁.1
    have mem₁ : Mem ids p v₁ s₂ := (mem.keep quiet₁.1).mono (by rw [same₂]) fun _ h => List.mem_append_left _ h
    obtain ⟨X, effects₁, quietX⟩ := quiet₁.2 _ effects₀
    have grows₁ : Grows (.map E) v₁ := fun L' h => by
      obtain ⟨X', h', -⟩ := quiet₁.2 L' h
      exact ⟨X', h'⟩
    have post₂ : PostAt A ids p r₀ s s₂ v₁ :=
      ⟨Steps.snoc (Steps.snoc steps step₁ (Vrr.CmdsKept.step step₁ (by rw [same₁])).from)
        step₂ (Vrr.CmdsKept.step step₂ rfl).from, by rw [same₂]; exact abs₁, mem₁, fixed₀.keep quiet₁.1, _, effects₁,
        by rw [same₂]; exact (sends₀.mono (fun _ h => List.mem_append_left _ h)
          (take_prefix (s'.procs p).log (show (s'.procs p).commitNum ≤ K by omega))).loud quietX⟩
    obtain ⟨E₁, rfl⟩ := base₁.map
    simp only [abs₁.view, Except.pure_eq_ok, Except.ok_bind]
    refine Yields.ret <| (broadcast_did (depth + 2) post₂ base₁ named₁ (M := .commit (s'.procs p).viewNum K)
      (fun to => ?_) (by simp [s₂])).mono fun _ ⟨post', _, keeps', grows', _⟩ =>
        ⟨post'.post, grows₁.trans grows', keeps' _ (by decide) _ base₁.op,
          fun key hk x h => keeps' _ (fun m => hk (by simp only [emitKeys, List.mem_singleton] at m; simp [m]))
            _ (keep _ _ hk h),
          fun O' m hO ack hm => ⟨K, atLeast O' m hO ack hm, keeps' _ (by decide) _ base₁.commit⟩⟩
    refine Or.inr (Or.inr (Or.inl ⟨_, _, ?_, ?_, ?_, rfl⟩)) <;>
      simp [Bound, Term.getMapKeys_map, Term.mapLookup, ps₁]
  · have : ¬ ((s'.procs p).commitNum : Int) < K := by omega
    simp only [this, ↓reduceIte, Term.false, Except.ok_bind, Except.pure_eq_ok, Ret_ok]
    exact ⟨⟨s', steps, abs, mem, fixed₀, X₀, effects₀, sends₀⟩, Grows.refl _, base.op, Keeps.refl _ _,
      fun O' m hO ack hm => ⟨(s'.procs p).commitNum, by have := atLeast O' m hO ack hm; omega, base.commit⟩⟩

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

/-- What the normal primary did on a PREPARE-OK for op `n` from `q` (§5.4):
it remembers `q`'s acknowledgement at `n` or above, forgets none, and has
committed every op that `f` backups acknowledge within its log. -/
def OkDid (ids : Vrr.Replica c → Term) (q : Vrr.Replica c) (n len : Nat) (r v : Term) : Prop :=
  Keeps ("prepare_oks" :: "effects" :: committedKeys) r v ∧ ∃ O', Bound "prepare_oks" v (.map O') ∧
    (∀ O, Bound "prepare_oks" r (.map O) → ∀ x a, Term.mapLookup O (ids x) = some (.integer a) →
      ∃ b, a ≤ b ∧ Term.mapLookup O' (ids x) = some (.integer b)) ∧
    (∃ b, n ≤ b ∧ Term.mapLookup O' (ids q) = some (.integer b)) ∧
    ∀ m, Acked ids O' m → m ≤ len → ∃ K : Nat, m ≤ K ∧ Bound "commit_number" v (.integer K)

open Elixir.Vsr.Replica in
theorem prepare_ok_post (depth : Nat) {ids : Vrr.Replica c → Term} {p q : Vrr.Replica c} {s : Vrr.Sys c Term}
    {r e : Term} {v n : Nat} {L : List Term}
    (event : PrepareOkEvent ids e v n q) (named : Named (disp (depth + 2)) ids p r)
    (base : Base r L L.length (.integer (s.procs p).commitNum)) (abs : Abs r (s.procs p)) (mem : Mem ids p r s)
    (effects : Bound "effects" r .nil) (sent : .prepareOk v n q.val ∈ s.msgs) {G : Prop}
    (strict : G → Vrr.CmdsOk CmdGood s) :
    Ret G (fun v' => Post A ids p r s v' ∧ ((s.procs p).status = .normal → v = (s.procs p).viewNum →
      p = Vrr.primary c v → q ≠ p → OkDid ids q n (s.procs p).log.length r v'))
      («prepare_ok_impl/2» (disp (depth + 2)) e r) := by
  obtain ⟨E, rfl⟩ := abs.map
  obtain ⟨Ev, rfl, -⟩ := Term.getMapKeys_eq_cons event.struct
  unfold «prepare_ok_impl/2»
  simp only [event.struct, event.view, event.replica, normal_message_view_eq abs, Except.pure_eq_ok,
    Except.ok_bind]
  unfold nmv
  by_cases normal : (s.procs p).status = .normal
  case neg =>
    simp only [normal, ne_eq, not_false_eq_true, ↓reduceIte, Ret_ok]
    exact ⟨⟨s, PostAt.start abs mem effects⟩, fun h => by first | exact h.elim | exact absurd h normal⟩
  by_cases old : v < (s.procs p).viewNum
  · simp only [normal, old, ne_eq, not_true_eq_false, ↓reduceIte, Ret_ok]
    exact ⟨⟨s, PostAt.start abs mem effects⟩, fun _ h => by omega⟩
  by_cases later : (s.procs p).viewNum < v
  · simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, Except.ok_bind]
    exact Yields.ret ((later_post depth named abs mem effects normal later sent rfl).mono
      fun _ h => ⟨h, fun _ h => by omega⟩)
  have current : v = (s.procs p).viewNum := by omega
  subst current
  simp only [normal, old, later, ne_eq, not_true_eq_false, ↓reduceIte, primary?_eq named abs, named.self,
    ne_ids named, Except.ok_bind]
  by_cases go : p = Vrr.primary c (s.procs p).viewNum ∧ q ≠ p
  · simp only [decide_eq_true go.1, decide_eq_true go.2, boolTerm, Except.andAlso_true, Except.ok_bind]
    obtain ⟨O, oks, acked⟩ := mem.oks
    refine Ret.bind (Yields.ret ((record_ok_post (PostAt.start (A := A) (r₀ := .map E) abs mem effects) named base
      event.replica event.op go.2 sent).and_returns (record_ok_did named oks
        (fun kv h => by obtain ⟨x, a, eq, -⟩ := acked kv h; exact ⟨x, a, eq⟩) event.replica event.op)))
      fun v₁ ⟨⟨post₁, named₁, base₁⟩, keeps₁, O', oks', grew, has⟩ => ?_
    obtain ⟨E₁, rfl⟩ := base₁.map
    obtain ⟨L', log', logAbs⟩ := abs.log
    have hL : L = L' := list_inj (bound_unique base.log log')
    subst hL
    refine (commit_prepared_post depth post₁ named₁ base₁ normal go.1.symm strict).mono
      fun v' ⟨post', _, _, kept', done'⟩ => ⟨post', fun _ _ _ _ => ⟨fun key hk x h =>
        kept' key (fun m => hk (List.mem_cons_of_mem _ m)) x (keeps₁ key (fun m => hk (by
          simp only [List.mem_singleton] at m; simp [m])) x h), O',
        kept' _ (by simp [committedKeys]) _ oks', fun O₀ h₀ => ?_, has,
        fun m ack hm => done' O' m oks' ack (by rw [logAbs.length]; exact hm)⟩⟩
    obtain rfl : O₀ = O := by have := bound_same h₀ oks; simpa using this
    exact grew
  · have no : Except.andAlso (Except.ok (boolTerm (decide (p = Vrr.primary c (s.procs p).viewNum))))
        (Except.ok (boolTerm (decide ¬q = p))) true = .ok (.atom "false") := by
      by_cases h1 : p = Vrr.primary c (s.procs p).viewNum
      · have h2 : q = p := Classical.byContradiction fun h2 => go ⟨h1, h2⟩
        rw [decide_eq_true h1, decide_eq_false (show ¬¬q = p from fun h => h h2)]; rfl
      · rw [decide_eq_false h1]; rfl
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [no, member, Except.ok_bind, Except.guard_ok, Term.true, Ret_ok]
    exact ⟨⟨s, PostAt.start abs mem effects⟩, fun _ _ h1 h2 => absurd ⟨h1, h2⟩ go⟩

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
    Refines A ids p [.prepareOk v n q.val] r r' effs :=
  refines_of_route (fun s abs mem known => by
    have hC : C = (s.procs p).commitNum := by
      have := bound_unique base.commit abs.commit
      simp only [Term.integer.injEq] at this; omega
    subst hC
    rw [route_prepare_ok depth event]
    exact (prepare_ok_post depth event named base abs mem effects (known _ (by simp)) (G := False)
      False.elim).returns.mono fun _ h => h.1) stepped

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
