module

public import Refine.Prepare

@[expose] public section

/-! The primary's quorum count: the op-number that `prepared_by/2` finds has
PREPARE-OKs from `f` different backups, the model's `ackers` (§5.4). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

theorem lists_reverse_eq (l : List Term) : Erlang.lists.«reverse/1» (Term.list l) = .ok (Term.list l.reverse) := by
  unfold Erlang.lists.«reverse/1»
  match l with
  | [] => rfl
  | [a] => rfl
  | [a, b] => rfl
  | a :: b :: c :: rest =>
    simp only [Term.list_cons]
    rw [Erlang.lists.«reverse/2_lists»]
    simp [Term.list_cons]

theorem sort_desc_eq (d : Dispatcher) (l : List Term) :
    Elixir.Enum.«sort/2» d (Term.list l) (.atom "desc") = .ok (Term.list (Term.sort l).reverse) := by
  unfold Elixir.Enum.«sort/2»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  simp only [Erlang.lists.«sort/1», Term.properList?_list, Except.ok_bind]
  exact lists_reverse_eq _

/-- The `f`-th largest term `m` of `l` is at most `f` of the terms. -/
theorem desc_count {l rest : List Term} {m : Term} {f : Nat} (one : 1 ≤ f)
    (drop : (Term.sort l).reverse.drop (f - 1) = m :: rest) :
    f ≤ (l.filter fun x => Term.sortLE m x).length := by
  have desc : (Term.sort l).reverse.Pairwise fun a b => Term.sortLE b a = true :=
    List.pairwise_reverse.mpr (Term.ascending_sort l)
  have split := List.take_append_drop (f - 1) (Term.sort l).reverse
  rw [drop] at split
  have long : f - 1 ≤ (Term.sort l).reverse.length := by
    have := congrArg List.length drop; simp only [List.length_drop, List.length_cons] at this; omega
  rw [← split] at desc
  obtain ⟨-, -, across⟩ := List.pairwise_append.mp desc
  have perm : ((Term.sort l).reverse).Perm l := (List.reverse_perm _).trans (Term.sort_perm l)
  have count := (perm.filter fun x => Term.sortLE m x).length_eq
  rw [← count, ← split, List.filter_append, List.length_append]
  have all : ((Term.sort l).reverse.take (f - 1)).filter (fun x => Term.sortLE m x) =
      (Term.sort l).reverse.take (f - 1) :=
    List.filter_eq_self.mpr fun a ha => across a ha m List.mem_cons_self
  rw [all, List.length_take, Nat.min_eq_left long]
  have self : Term.sortLE m m = true := by simp [Term.sortLE]
  simp [List.filter_cons, self]
  omega

theorem ids_inj {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) {q q' : Vrr.Replica c} (same : ids q = ids q') : q = q' := by
  have exact := named.exact q q'
  rw [same, Erlang.erlang.«=:=/2_self»] at exact
  by_cases ne : q = q'
  · exact ne
  · simp [ne, boolTerm, Term.true, Term.false] at exact

/-- The replica a name names, if any. -/
noncomputable def nameOf (ids : Vrr.Replica c → Term) (t : Term) : Nat :=
  open Classical in if h : ∃ q, ids q = t then (Classical.choose h).val else 0

theorem nameOf_ids {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) (q : Vrr.Replica c) : nameOf ids (ids q) = q.val := by
  have h : ∃ q', ids q' = ids q := ⟨q, rfl⟩
  simp only [nameOf, h, dite_true]
  rw [ids_inj named (Classical.choose_spec h)]

theorem nodup_map_pairwise {α β : Type} [DecidableEq β] {R : α → α → Prop} {h : α → β} :
    ∀ {l : List α}, l.Pairwise R → (∀ a ∈ l, ∀ b ∈ l, R a b → h a ≠ h b) → (l.map h).Nodup
  | [], _, _ => List.nodup_nil
  | a :: l, pw, ne => by
    obtain ⟨head, tail⟩ := List.pairwise_cons.mp pw
    refine List.nodup_cons.mpr ⟨fun m => ?_, nodup_map_pairwise tail fun x hx y hy => ne x (by simp [hx]) y (by simp [hy])⟩
    obtain ⟨b, hb, same⟩ := List.mem_map.mp m
    exact ne a List.mem_cons_self b (List.mem_cons_of_mem _ hb) (head b hb) same.symm

/-- The PREPARE-OKs the primary remembers at or above `m` come from as many
different backups, each of which covers op `k ≤ m`. -/
theorem oks_card {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    {s : Vrr.Sys c Term} (named : Named d ids p r) {O : List (Term × Term)}
    (oks : ∀ kv ∈ O, ∃ (q : Vrr.Replica c) (n : Nat),
      kv = (ids q, .integer n) ∧ q ≠ p ∧ .prepareOk (s.procs p).viewNum n q.val ∈ s.msgs)
    {m : Int} {k : Nat} (le : (k : Int) ≤ m) :
    (((Term.mapEntries O).map Prod.snd).filter fun x => Term.sortLE (.integer m) x).length ≤
      Vrr.card (Vrr.ackers s (s.procs p).viewNum k p.val) := by
  rw [List.filter_map, List.length_map]
  let F := (Term.mapEntries O).filter ((fun x => Term.sortLE (.integer m) x) ∘ Prod.snd)
  have sub : F.Sublist (Term.mapEntries O) := List.filter_sublist
  have inO : ∀ kv ∈ F, ∃ (q : Vrr.Replica c) (n : Nat), kv = (ids q, .integer n) ∧ q ≠ p ∧
      .prepareOk (s.procs p).viewNum n q.val ∈ s.msgs ∧ k ≤ n := fun kv hkv => by
    obtain ⟨q, n, rfl, ne, sent⟩ := oks kv (Term.mem_of_mem_mapEntries (sub.subset hkv))
    have above := (List.mem_filter.mp hkv).2
    simp only [Function.comp, Term.sortLE, Term.compare_integers] at above
    have : m ≤ n := by
      by_cases h : m ≤ n
      · exact h
      · have h1 : ¬ m < n := by omega
        have h2 : ¬ m = n := by omega
        simp [Ord.compare, compareOfLessAndEq, h1, h2] at above
    exact ⟨q, n, rfl, ne, sent, by omega⟩
  have := Vrr.length_le_of_nodup_subset (l := F.map (fun kv => nameOf ids kv.1))
    (m := (Vrr.ackers s (s.procs p).viewNum k p.val).eraseDups)
    (nodup_map_pairwise ((Term.mapEntries_distinct O).sublist sub) fun a ha b hb distinct same => by
      obtain ⟨qa, na, rfl, -⟩ := inO a ha
      obtain ⟨qb, nb, rfl, -⟩ := inO b hb
      simp only [nameOf_ids named] at same
      have : qa = qb := Fin.ext same
      subst this
      simp at distinct)
    (Vrr.nodup_eraseDups _) fun x hx => by
      obtain ⟨kv, hkv, rfl⟩ := List.mem_map.mp hx
      obtain ⟨q, n, rfl, ne, sent, kn⟩ := inO kv hkv
      refine List.mem_eraseDups.mpr (List.mem_filterMap.mpr ⟨_, sent, ?_⟩)
      have ne' : ¬ (q : Nat) = p := fun h => ne (Fin.ext h)
      simp [Vrr.ackFrom, ne', kn, nameOf_ids named]
  simpa [Vrr.card, F] using this

/-- What `prepared_by/2` finds: an op `K` within the log that `f` backups
have prepared, or nothing (`0`). -/
def Prepared (s : Vrr.Sys c Term) (p : Vrr.Replica c) (n : Nat) (t : Term) : Prop :=
  ∃ K : Nat, t = .integer K ∧ K ≤ n ∧ (K = 0 ∨ c.f ≤ Vrr.card (Vrr.ackers s (s.procs p).viewNum K p.val))

open Elixir.Vsr.Replica in
theorem prepared_by_quorum (d : Dispatcher) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {s : Vrr.Sys c Term} {r : Term} {L : List Term} {C : Term} (named : Named d ids p r)
    (base : Base r L L.length C) {O : List (Term × Term)} (bound : Bound "prepare_oks" r (.map O))
    (oks : ∀ kv ∈ O, ∃ (q : Vrr.Replica c) (n : Nat),
      kv = (ids q, .integer n) ∧ q ≠ p ∧ .prepareOk (s.procs p).viewNum n q.val ∈ s.msgs) :
    Returns (Prepared s p L.length) («prepared_by/2» d r (.integer c.f)) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «prepared_by/2»
  split
  · simp only [base.op, Except.pure_eq_ok, Returns_ok]
    exact ⟨L.length, rfl, Nat.le_refl _, .inr (by rename_i h; simp at h; omega)⟩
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
  | .nil, _ => simp only [Term.list, List.foldr_nil, Except.pure_eq_ok, Returns_ok]; exact ⟨0, rfl, by omega, .inl rfl⟩
  | x :: rest, hd =>
    have count := desc_count one hd
    have mem : x ∈ (Term.mapEntries O).map Prod.snd := by
      have : x ∈ (Term.sort ((Term.mapEntries O).map Prod.snd)).reverse.drop (c.f - 1) := by
        rw [hd]; exact List.mem_cons_self
      simpa using List.mem_of_mem_drop this
    obtain ⟨kv, hkv, rfl⟩ := List.mem_map.mp mem
    obtain ⟨q, n, rfl, -⟩ := oks kv (Term.mem_of_mem_mapEntries hkv)
    simp only [Term.list, List.foldr_cons, base.op, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«min/2_integers»]
    simp only [Returns_ok]
    refine ⟨min n L.length, by simp only [Term.integer.injEq]; omega, by omega, .inr ?_⟩
    exact Nat.le_trans count (oks_card named oks (by omega))

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
