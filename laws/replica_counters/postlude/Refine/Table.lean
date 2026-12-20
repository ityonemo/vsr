module

public import Refine.Step

@[expose] public section

/-! The client table agrees with the log (`TableOk`, §6.5): recording a
request, or the result of executing one, keeps it. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

theorem emit_eq {E : List (Term × Term)} {L : List Term} (effects : Bound "effects" (.map E) (Term.list L))
    (x : Term) : Elixir.Vsr.Replica.«emit/2» (.map E) x =
      .ok (.map (Term.mapPut (.atom "effects") (Term.list (x :: L)) E)) := by
  unfold Elixir.Vsr.Replica.«emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok,
    Term.true, update_bound effects]

theorem bound_unique {k : String} {v x y : Term} (hx : Bound k v x) (hy : Bound k v y) : x = y :=
  (List.cons.inj (hx.symm.trans hy)).1

theorem list_inj : ∀ {a b : List Term}, Term.list a = Term.list b → a = b
  | [], [], _ => rfl
  | x :: xs, y :: ys, h => by
    simp only [Term.list, List.foldr_cons, Term.cons.injEq] at h
    obtain ⟨rfl, h⟩ := h
    rw [list_inj (a := xs) (b := ys) h]
  | [], _ :: _, h => by simp [Term.list] at h
  | _ :: _, [], h => by simp [Term.list] at h

theorem le_true_iff {a b : Term} :
    Erlang.erlang.«=</2» a b = .ok Term.true ↔ (Term.compare (Term.fuel a b) a b).isLE := by
  simp only [Erlang.erlang.«=</2»]
  split <;> simp_all [Term.true, Term.false]

theorem le_trans {a b c : Term} (first : Erlang.erlang.«=</2» a b = .ok Term.true)
    (second : Erlang.erlang.«=</2» b c = .ok Term.true) : Erlang.erlang.«=</2» a c = .ok Term.true :=
  le_true_iff.mpr (Term.compare_isLE_trans (le_true_iff.mp first) (le_true_iff.mp second))

theorem le_refl (a : Term) : Erlang.erlang.«=</2» a a = .ok Term.true :=
  le_true_iff.mpr (by simp)

/-- Not greater is at most. -/
theorem le_of_not_gt {a b : Term} (not_gt : Erlang.erlang.«>/2» a b ≠ .ok Term.true) :
    Erlang.erlang.«=</2» a b = .ok Term.true := by
  simp only [Erlang.erlang.«>/2»] at not_gt
  apply le_true_iff.mpr
  cases h : Term.compare (Term.fuel a b) a b <;> simp_all [Term.true, Term.false]

/-- Not at least is less. -/
theorem lt_of_not_ge {a b : Term} (not_ge : Erlang.erlang.«>=/2» a b ≠ .ok Term.true) :
    Erlang.erlang.«</2» a b = .ok Term.true := by
  simp only [Erlang.erlang.«>=/2», Erlang.erlang.«</2»] at not_ge ⊢
  cases h : Term.compare (Term.fuel a b) a b <;> simp_all [Term.true, Term.false]

/-- A value the table may hold for a client. -/
def Record (v : Term) : Prop :=
  ∃ rec res : Term, v = .tuple #[rec, res] ∧ (res = .atom "pending" ∨ ∃ x, res = .tuple #[.atom "executed", x])

/-- Recording request `q` of client `c`, later than its record if it has one,
keeps the table in agreement with the log. -/
theorem TableOk.put {T : List (Term × Term)} {L : List Term} (table : TableOk T L) {c q res : Term}
    (kind : res = .atom "pending" ∨ ∃ x, res = .tuple #[.atom "executed", x])
    (later : Term.mapLookup T c = none ∨
      ∃ rec res', Term.mapLookup T c = some (.tuple #[rec, res']) ∧ Erlang.erlang.«=</2» rec q = .ok Term.true) :
    TableOk (Term.mapPut c (.tuple #[q, res]) T) L := by
  refine ⟨fun key v found => ?_, fun e he => ?_⟩
  · rw [Term.mapLookup_mapPut] at found
    split at found
    · simp only [Option.some.injEq] at found
      exact ⟨q, res, found.symm, kind⟩
    · exact table.1 key v found
  · obtain ⟨client, qe, rec, res₀, hc, hq, found, le⟩ := table.2 e he
    by_cases same : Term.compareExact (Term.fuel client c) client c = .eq
    · refine ⟨client, qe, q, res, hc, hq, by rw [Term.mapLookup_mapPut, if_pos same], ?_⟩
      rw [Term.mapLookup_congr same] at found
      rcases later with none | ⟨rec', res', found', le'⟩
      · rw [found] at none; simp at none
      · rw [found] at found'
        simp only [Option.some.injEq, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at found'
        obtain ⟨rfl, rfl⟩ := found'
        exact le_trans le le'
    · exact ⟨client, qe, rec, res₀, hc, hq, by rw [Term.mapLookup_mapPut, if_neg same]; exact found, le⟩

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

/-- Every record of `T'` is one of `T`, under the same key to `=:=`, or a
pending one: a table rewritten without recording results. -/
def FromTable (T T' : List (Term × Term)) : Prop :=
  ∀ kv ∈ T', (∃ e ∈ T, e.2 = kv.2 ∧ Same kv.1 e.1) ∨ ∃ q, kv.2 = .tuple #[q, .atom "pending"]

theorem FromTable.refl (T : List (Term × Term)) : FromTable T T :=
  fun kv h => .inl ⟨kv, h, rfl, Term.compareExact_self _⟩

theorem FromTable.trans {T T' T'' : List (Term × Term)} (a : FromTable T T') (b : FromTable T' T'') :
    FromTable T T'' := by
  intro kv h
  rcases b kv h with ⟨e, he, h2, same⟩ | pending
  · rcases a e he with ⟨e', he', h2', same'⟩ | ⟨q, hq⟩
    · exact .inl ⟨e', he', h2'.trans h2, Term.compareExact_eq_trans same same'⟩
    · exact .inr ⟨q, h2 ▸ hq⟩
  · exact .inr pending

theorem mem_mapPutAll {kv : Term × Term} : ∀ {E ps : List (Term × Term)}, kv ∈ Term.mapPutAll E ps →
    kv ∈ E ∨ ∃ p ∈ ps, p.2 = kv.2 ∧ Same p.1 kv.1
  | E, [], h => .inl h
  | E, p :: ps, h => by
    simp only [Term.mapPutAll, List.foldl_cons] at h
    rcases mem_mapPutAll (E := Term.mapPut p.1 p.2 E) (ps := ps) h with h | ⟨p', hp', h2, same⟩
    · rcases mem_mapPut h with h | ⟨h2, same, -⟩
      · exact .inl h
      · exact .inr ⟨p, List.mem_cons_self, h2.symm, same⟩
    · exact .inr ⟨p', List.mem_cons_of_mem _ hp', h2, same⟩

open Elixir.Vsr.Replica in
/-- Recording the result of a log entry keeps the table in agreement with the
log: the entry's request is at least its client's record, or the record is
left alone. -/
theorem record_result_ok {T : List (Term × Term)} {L : List Term} (table : TableOk T L) {e : Term}
    (he : e ∈ L) (result : Term) {client q : Term} (hc : Bound "client_id" e client)
    (hq : Bound "request_number" e q) :
    Yields (fun t => ∃ T', t = .map T' ∧ TableOk T' L ∧ ∀ kv ∈ T', kv ∈ T ∨
        (kv.2 = .tuple #[q, .tuple #[.atom "executed", result]] ∧
          Term.compareExact (Term.fuel client kv.1) client kv.1 = .eq))
      («record_result/3» (.map T) e result) := by
  obtain ⟨c', q', rec, res₀, hc', -, found, -⟩ := table.2 e he
  rw [bound_unique hc' hc] at found
  obtain ⟨Ee, rfl⟩ := hc.map
  have map_get : Erlang.erlang.«map_get/2» (.atom "request_number") (.map Ee) = .ok q := by
    simp [Erlang.erlang.«map_get/2», bound_iff.mp hq]
  obtain ⟨rec₀, res₁, same, kind⟩ := table.1 _ _ found
  simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at same
  obtain ⟨rfl, rfl⟩ := same
  unfold «record_result/3»
  simp only [hc, hq, Bound, Except.pure_eq_ok, Except.ok_bind, Erlang.maps.«find/2», found, map_get,
    Except.tryWith_ok]
  by_cases gt : Erlang.erlang.«>/2» rec q = .ok Term.true
  · simp only [gt, Except.tryWith_ok, Except.guard_ok, Term.true, Yields_ok]
    exact ⟨T, rfl, table, fun kv h => .inl h⟩
  · have gtf : Erlang.erlang.«>/2» rec q = .ok Term.false := by
      simp only [Erlang.erlang.«>/2»] at gt ⊢
      split <;> simp_all
    have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
    simp only [gtf, Except.tryWith_ok, Except.guard_ok, Term.false, member, Erlang.erlang.«is_map/1»,
      Term.true, Erlang.maps.«put/3», Yields_ok]
    split
    · rename_i h; simp at h
    simp only [Yields_ok]
    exact ⟨_, rfl, table.put (.inr ⟨result, rfl⟩) (.inr ⟨rec, res₀, found, le_of_not_gt gt⟩),
      fun kv h => (mem_mapPut h).imp id fun h => ⟨h.1, h.2.1⟩⟩

/-- A log entry: a map naming its client and request. -/
def Keyed (e : Term) : Prop := ∃ c q : Term, Bound "client_id" e c ∧ Bound "request_number" e q

theorem TableOk.shape {T : List (Term × Term)} {L : List Term} (table : TableOk T L) : TableOk T [] :=
  ⟨table.1, by simp⟩

open Elixir.Vsr.Replica in
/-- Recording a request appended to the log keeps the table in agreement with
the longer log. -/
theorem record_request_ok {T : List (Term × Term)} {L : List Term} (table : TableOk T L) {e : Term}
    (keyed : Keyed e) :
    Yields (fun t => ∃ T', t = .map T' ∧ TableOk T' (L ++ [e]) ∧ FromTable T T') («record_request/2» (.map T) e) := by
  obtain ⟨c, q, hc, hq⟩ := keyed
  obtain ⟨Ee, rfl⟩ := hc.map
  have map_get : Erlang.erlang.«map_get/2» (.atom "request_number") (.map Ee) = .ok q := by
    simp [Erlang.erlang.«map_get/2», bound_iff.mp hq]
  have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
  have added : ∀ {T'}, TableOk T' L → Term.mapLookup T' c = some (.tuple #[q, .atom "pending"]) →
      TableOk T' (L ++ [.map Ee]) := fun ok found => ⟨ok.1, fun e' he' => by
    rcases List.mem_append.mp he' with h | h
    · exact ok.2 e' h
    · simp only [List.mem_singleton] at h
      subst h
      exact ⟨c, q, q, _, hc, hq, found, le_refl q⟩⟩
  unfold «record_request/2»
  simp only [hc, hq, Bound, Except.pure_eq_ok, Except.ok_bind, Erlang.maps.«find/2», map_get,
    Except.tryWith_ok]
  cases found : Term.mapLookup T c with
  | none =>
    simp only [Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, Erlang.maps.«put/3»,
      Yields_ok]
    refine ⟨_, rfl, added (table.put (.inl rfl) (.inl found)) (by simp), fun kv h => ?_⟩
    rcases mem_mapPut h with h | ⟨h2, -, -⟩
    · exact FromTable.refl T kv h
    · exact .inr ⟨q, h2⟩
  | some v =>
    obtain ⟨rec, res, rfl, kind⟩ := table.1 _ _ found
    simp only [Except.ok_bind]
    by_cases ge : Erlang.erlang.«>=/2» rec q = .ok Term.true
    · simp only [ge, Except.tryWith_ok, Except.guard_ok, Term.true, Yields_ok]
      refine ⟨T, rfl, ⟨table.1, fun e' he' => ?_⟩, FromTable.refl T⟩
      rcases List.mem_append.mp he' with h | h
      · exact table.2 e' h
      · simp only [List.mem_singleton] at h
        subst h
        refine ⟨c, q, rec, res, hc, hq, found, ?_⟩
        rw [← Erlang.erlang.«>=/2_eq»]; exact ge
    · have gef : Erlang.erlang.«>=/2» rec q = .ok Term.false := by
        simp only [Erlang.erlang.«>=/2»] at ge ⊢
        split <;> simp_all
      have member : (Term.atom "false").isMember [Term.atom "false", Term.atom "nil"] = .atom "true" := by rfl
      simp only [gef, Except.tryWith_ok, Except.guard_ok, Term.false, member, Erlang.erlang.«is_map/1»,
        Term.true, Erlang.maps.«put/3»]
      split
      · rename_i h; simp at h
      simp only [Yields_ok]
      have lt := lt_of_not_ge ge
      refine ⟨_, rfl, added (table.put (.inl rfl) (.inr ⟨rec, res, found, ?_⟩)) (by simp), fun kv h => ?_⟩
      rotate_left
      · rcases mem_mapPut h with h | ⟨h2, -, -⟩
        · exact FromTable.refl T kv h
        · exact .inr ⟨q, h2⟩
      exact le_true_iff.mpr (by
        simp only [Erlang.erlang.«</2»] at lt
        split at lt <;> simp_all [Ordering.isLE, Ordering.isLT]
        rename_i h; cases hh : Term.compare (Term.fuel rec q) rec q <;> simp_all)

theorem lookup_mem {O : List (Term × Term)} {key v : Term} (found : Term.mapLookup O key = some v) :
    ∃ e ∈ O, Term.compareExact (Term.fuel key e.1) key e.1 = .eq ∧ e.2 = v := by
  simp only [Term.mapLookup, Option.map_eq_some_iff] at found
  obtain ⟨e, hfind, rfl⟩ := found
  refine ⟨e, List.mem_of_find?_eq_some hfind, ?_, rfl⟩
  have := List.find?_some hfind
  simpa [Term.equalExact_eq_decide] using this

theorem filter_list_sub (d : Dispatcher) (f : Term) :
    ∀ l : List Term, (∀ x ∈ l, Yields (fun _ => True) (d.pure f #[x])) →
      Yields (fun t => ∃ l', t = Term.list l' ∧ ∀ x ∈ l', x ∈ l) (Elixir.Enum.«filter_list/2» d (Term.list l) f)
  | [], _ => by unfold Elixir.Enum.«filter_list/2»; simp; exact ⟨[], rfl, by simp⟩
  | x :: rest, each => by
    unfold Elixir.Enum.«filter_list/2»
    have each' : ∀ y ∈ rest, Yields (fun _ => True) (d.pure f #[y]) := fun y hy =>
      each y (List.mem_cons_of_mem _ hy)
    refine Yields.bind (each x List.mem_cons_self) fun kept _ => ?_
    simp only [Except.guard_ok]
    split
    · exact (filter_list_sub d f rest each').mono fun _ ⟨l', h, sub⟩ =>
        ⟨l', h, fun y hy => List.mem_cons_of_mem _ (sub y hy)⟩
    · refine Yields.bind (filter_list_sub d f rest each') fun tail ⟨l, tail_eq, sub⟩ => ?_
      subst tail_eq
      simp only [Yields_pure]
      refine ⟨x :: l, rfl, fun y hy => ?_⟩
      rcases List.mem_cons.mp hy with rfl | hy
      · exact List.mem_cons_self
      · exact List.mem_cons_of_mem _ (sub y hy)

theorem filter_sub (d : Dispatcher) (f : Term) (l : List Term)
    (each : ∀ x ∈ l, Yields (fun _ => True) (d.pure f #[x])) :
    Yields (fun t => ∃ l', t = Term.list l' ∧ ∀ x ∈ l', x ∈ l) (Elixir.Enum.«filter/2» d (Term.list l) f) := by
  unfold Elixir.Enum.«filter/2»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  exact filter_list_sub d f l each

theorem pairList_of_pairs {R : Term × Term → Prop} :
    ∀ l : List Term, (∀ x ∈ l, ∃ p : Term × Term, x = .tuple #[p.1, p.2] ∧ R p) →
      ∃ ps, Term.pairList? (Term.list l) = some ps ∧ ∀ p ∈ ps, R p
  | [], _ => ⟨[], rfl, by simp⟩
  | x :: rest, each => by
    obtain ⟨p, rfl, hp⟩ := each x List.mem_cons_self
    obtain ⟨ps, hps, all⟩ := pairList_of_pairs rest fun y hy => each y (List.mem_cons_of_mem _ hy)
    refine ⟨p :: ps, ?_, fun q hq => ?_⟩
    · simp [Term.list, Term.pairList?] at hps ⊢
      simp [hps]
    · rcases List.mem_cons.mp hq with rfl | hq
      · exact hp
      · exact all q hq

/-- A map built from bindings of the table holds records of it. -/
theorem map_new_records (depth : Nat) {T : List (Term × Term)} (shape : TableOk T []) {l' : List Term}
    (sub : ∀ x ∈ l', x ∈ (Term.mapEntries T).map fun entry => Term.tuple #[entry.1, entry.2]) :
    Yields (fun t => ∃ T', t = .map T' ∧ TableOk T' [] ∧ FromTable T T')
      (Elixir.Map.«new/1» (disp depth) (Term.list l')) := by
  obtain ⟨ps, hps, all⟩ := pairList_of_pairs (R := fun p => p ∈ Term.mapEntries T) l' fun x hx => by
    obtain ⟨p, hp, rfl⟩ := List.mem_map.mp (sub x hx)
    exact ⟨p, rfl, hp⟩
  unfold Elixir.Map.«new/1»
  dsimp only
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true, Erlang.maps.«from_list/1», hps,
    Yields_ok]
  refine ⟨_, rfl, ⟨fun key v found => ?_, by simp⟩, fun kv h => ?_⟩
  rotate_left
  · rcases mem_mapPutAll h with h | ⟨p, hp, h2, same⟩
    · simp at h
    · have hp' := all p (by first | exact hp | exact List.mem_reverse.mp hp)
      obtain ⟨e, he, same', h3⟩ := lookup_mem (Term.mapLookup_of_mem_mapEntries hp')
      exact .inl ⟨e, he, h3.trans h2, Term.compareExact_eq_trans (Term.compareExact_eq_symm same) same'⟩
  rw [Term.mapLookup_mapPutAll] at found
  simp only [Term.mapLookup_nil, Option.or_none] at found
  obtain ⟨e, he, -, rfl⟩ := lookup_mem found
  exact shape.1 _ _ (Term.mapLookup_of_mem_mapEntries (all e (List.mem_reverse.mp he)))

theorem reduce_foldl_mem (d : Dispatcher) (P : List Term → Term → Prop) (f : Term) (l₀ : List Term)
    (step : ∀ done x a, x ∈ l₀ → P done a → Returns (P (done ++ [x])) (d.pure f #[x, a])) :
    ∀ (l done : List Term) (a : Term), (∀ x ∈ l, x ∈ l₀) → P done a →
      Returns (P (done ++ l)) (Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d (Term.list l) a f)
  | [], done, a, _, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [Term.list, Erlang.erlang.«is_function/2», List.append_nil]
    split <;> simp_all [Erlang.erlang.«error/2»] <;> split <;> simp_all
  | x :: rest, done, a, sub, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    refine Returns.bind (step done x a (sub x List.mem_cons_self) holds) fun a' holds' => ?_
    have := reduce_foldl_mem d P f l₀ step rest (done ++ [x]) a'
      (fun y hy => sub y (List.mem_cons_of_mem _ hy)) holds'
    simpa using this

theorem reduce_list_mem (d : Dispatcher) (P : List Term → Term → Prop) (f : Term) (l : List Term)
    (step : ∀ done x a, x ∈ l → P done a → Returns (P (done ++ [x])) (d.pure f #[x, a])) (a : Term)
    (holds : P [] a) : Returns (P l) (Elixir.Enum.«reduce/3» d (Term.list l) a f) := by
  unfold Elixir.Enum.«reduce/3»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  simpa using reduce_foldl_mem d P f l step l [] a (fun _ h => h) holds

open Elixir.Vsr.Replica in
/-- Rebuilding the client table from the log, over the table's executed
results, gives a table that agrees with the log. -/
theorem rebuild_table (depth : Nat) {v : Term} {L : List Term} {O C : Int} {T : List (Term × Term)}
    (base : Base v L O (.integer C)) (bound : Bound "client_table" v (.map T)) (shape : TableOk T [])
    (keyed : ∀ e ∈ L, Keyed e) :
    Yields (fun v' => ∃ T', Bound "client_table" v' (.map T') ∧ TableOk T' L ∧ FromTable T T')
      («rebuild_client_table/1» (disp depth) v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «rebuild_client_table/1»
  simp only [bound, Erlang.maps.«to_list/1», Except.pure_eq_ok, Except.ok_bind]
  refine Yields.bind (filter_sub _ _ _ (fun x hx => ?_)) fun l ⟨l', hl, sub⟩ => ?_
  · obtain ⟨kv, hkv, rfl⟩ := List.mem_map.mp hx
    obtain ⟨rec, res, same, -⟩ := shape.1 _ _ (Term.mapLookup_of_mem_mapEntries hkv)
    obtain ⟨k, y⟩ := kv
    simp only at same
    subst same
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-rebuild_client_table/1-fun-0-/1».pure]
    unfold «-rebuild_client_table/1-fun-0-/1»
    simp [Erlang.erlang.«/=/2»]
  subst hl
  refine Yields.bind (map_new_records _ shape sub) fun t ⟨T₀, ht, ok₀, from₀⟩ => ?_
  subst ht
  simp only [base.log, Except.pure_eq_ok, Except.ok_bind]
  refine Yields.bind ((ret_reduce_list_mem (G := True) _
    (fun done a => ∃ T', a = .map T' ∧ TableOk T' done ∧ FromTable T T') _ rfl L
    (fun done x a hx ⟨A, ha, okA, fromA⟩ => ?_) _ ⟨T₀, rfl, ok₀, from₀⟩).yields trivial)
    fun t' ⟨T', ht', ok', from'⟩ => ?_
  · subst ha
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-rebuild_client_table/1-fun-1-/2».pure]
    unfold «-rebuild_client_table/1-fun-1-/2»
    exact Yields.ret <| (record_request_ok okA (keyed x hx)).mono fun t ⟨T'', ht, ok'', from''⟩ =>
      ⟨T'', ht, ok'', fromA.trans from''⟩
  subst ht'
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound bound, Yields_ok]
  exact ⟨T', Bound.put_same, ok', from'⟩

/-- Every entry of an abstracted log names its client and request. -/
theorem LogAbs.keyed : ∀ {m : Nat} {L cmds : List Term}, LogAbs m L cmds → ∀ e ∈ L, Keyed e
  | _, [], _, _, _, h => by simp at h
  | m, e :: es, cmd :: cmds, ⟨entry, rest⟩, e', h => by
    rcases List.mem_cons.mp h with rfl | h
    · obtain ⟨client, request, op, -, hc, hq, -, -⟩ := entry
      exact ⟨client, request, hc, hq⟩
    · exact LogAbs.keyed rest e' h
  | _, _ :: _, [], abs, _, _ => abs.elim

theorem LogAbs.length : ∀ {n : Nat} {L cmds : List Term}, LogAbs n L cmds → L.length = cmds.length
  | _, [], [], _ => rfl
  | _, _ :: _, _ :: _, h => by simp [LogAbs.length h.2]
  | _, [], _ :: _, h => h.elim
  | _, _ :: _, [], h => h.elim

/-- The op-number of a log abstracted as `cmds` is `cmds`'s length. -/
theorem op_bound {v : Term} {L cmds : List Term} {m : Nat} {O : Int} (op : Bound "op_number" v (.integer O))
    (logAbs : LogAbs m L cmds) (length : O = L.length) : Bound "op_number" v (.integer cmds.length) := by
  rw [← logAbs.length, ← length]; exact op

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
