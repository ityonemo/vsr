module

public import Counters.View
public import Counters.Pin

@[expose] public section

/-! DO-VIEW-CHANGEs that agree, and the view a primary starts from them. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

theorem Bound.unique {k : String} {v x y : Term} (first : Bound k v x) (second : Bound k v y) : x = y := by
  unfold Bound at *
  rw [first] at second
  exact List.singleton_inj.mp second

theorem Term.list_inj : ∀ {a b : List Term}, Term.list a = Term.list b → a = b
  | [], [], _ => rfl
  | [], _ :: _, h => by simp [Term.list] at h
  | _ :: _, [], h => by simp [Term.list] at h
  | x :: xs, y :: ys, h => by
    simp only [Term.list, Term.cons.injEq] at h
    rw [h.1, Term.list_inj h.2]

/-- What a DO-VIEW-CHANGE reports: the last normal view, a log and a
commit-number within it. -/
def Info (m : Term) (a : Int) (l : List Term) (c : Int) : Prop :=
  Bound "last_normal_view" m (.integer a) ∧ Bound "log" m (Term.list l) ∧
    Bound "commit_number" m (.integer c) ∧ 0 ≤ c ∧ c ≤ (l.length : Int)

theorem Info.unique {m : Term} {a a' : Int} {l l' : List Term} {c c' : Int}
    (first : Info m a l c) (second : Info m a' l' c') : a = a' ∧ l = l' ∧ c = c' := by
  obtain ⟨a1, l1, c1, -⟩ := first
  obtain ⟨a2, l2, c2, -⟩ := second
  refine ⟨?_, Term.list_inj (l1.unique l2), ?_⟩
  · have := a1.unique a2; simpa using this
  · have := c1.unique c2; simpa using this

/-- A well-formed DO-VIEW-CHANGE. -/
def Dvc (m : Term) : Prop := ∃ a l c, Info m a l c

/-- DO-VIEW-CHANGEs that agree: a message's commit-number is within the log
of every message from as late a normal view. -/
structure Agreeing (S : Term → Prop) : Prop where
  dvc : ∀ m, S m → Dvc m
  agree : ∀ m o a l c a' l' c', S m → S o → Info m a l c → Info o a' l' c' → a' ≤ a ∨ c ≤ (l'.length : Int)

/-- `b` is a message of `ms` whose log ranks highest. -/
def Ranked (ms : List Term) (b : Term) : Prop :=
  ∃ a l c, Info b a l c ∧ b ∈ ms ∧
    ∀ m ∈ ms, ∀ a' l' c', Info m a' l' c' → a' < a ∨ (a' = a ∧ l'.length ≤ l.length)

theorem Ranked.covers {S : Term → Prop} (agreeing : Agreeing S) {ms : List Term} (within : ∀ m ∈ ms, S m)
    {b : Term} {a : Int} {l : List Term} {c : Int} (info : Info b a l c) (ranked : Ranked ms b)
    {m : Term} (member : m ∈ ms) {a' : Int} {l' : List Term} {c' : Int} (info' : Info m a' l' c') :
    c' ≤ (l.length : Int) := by
  obtain ⟨a0, l0, c0, info0, mem0, top⟩ := ranked
  obtain ⟨rfl, rfl, rfl⟩ := info0.unique info
  rcases agreeing.agree m b a' l' c' a0 l0 c0 (within m member) (within b mem0) info' info with later | inside
  · rcases top m member a' l' c' info' with earlier | ⟨rfl, shorter⟩
    · omega
    · have := info'.2.2.2.2; omega
  · exact inside

theorem reduce_foldl_ind (d : Dispatcher) (P : List Term → Term → Prop) (f : Term)
    (step : ∀ done x a, P done a → Returns (P (done ++ [x])) (d.pure f #[x, a])) :
    ∀ (l done : List Term) (a : Term), P done a →
      Returns (P (done ++ l)) (Elixir.Enum.«-reduce/3-lists^foldl/2-/3» d (Term.list l) a f)
  | [], done, a, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    simp only [Term.list, Erlang.erlang.«is_function/2», List.append_nil]
    split <;> simp_all [Erlang.erlang.«error/2»] <;> split <;> simp_all
  | x :: rest, done, a, holds => by
    unfold Elixir.Enum.«-reduce/3-lists^foldl/2-/3»
    refine Returns.bind (step done x a holds) fun a' holds' => ?_
    have := reduce_foldl_ind d P f step rest (done ++ [x]) a' holds'
    simpa using this

theorem reduce_list_ind (d : Dispatcher) (P : List Term → Term → Prop) (f : Term)
    (step : ∀ done x a, P done a → Returns (P (done ++ [x])) (d.pure f #[x, a])) (l : List Term) (a : Term)
    (holds : P [] a) : Returns (P l) (Elixir.Enum.«reduce/3» d (Term.list l) a f) := by
  unfold Elixir.Enum.«reduce/3»
  simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
  simpa using reduce_foldl_ind d P f step l [] a holds

theorem rank_gt (a b c d : Int) :
    Erlang.erlang.«>/2» (Term.tuple #[.integer a, .integer b]) (Term.tuple #[.integer c, .integer d]) =
      .ok (if c < a ∨ (c = a ∧ d < b) then Term.true else Term.false) := by
  unfold Erlang.erlang.«>/2»
  rw [Term.compare_tuple]
  simp [List.compareLex]
  congr 1
  rcases Int.lt_trichotomy a c with h | rfl | h
  · simp [Int.compare_eq_lt.mpr h]; omega
  · rcases Int.lt_trichotomy b d with h' | rfl | h'
    · simp [Int.compare_eq_lt.mpr h']; omega
    · simp
    · simp [Int.compare_eq_gt.mpr h']; omega
  · simp [Int.compare_eq_gt.mpr h]; omega

open Elixir.Vsr.Replica in
theorem log_rank_eq {m : Term} {a : Int} {l : List Term} {c : Int} (info : Info m a l c) :
    «log_rank/1» m = .ok (Term.tuple #[.integer a, .integer l.length]) := by
  obtain ⟨lnv, log, -⟩ := info
  unfold «log_rank/1»
  simp [lnv, log, Erlang.erlang.«length/1_list»]

open Elixir.Vsr.Replica in
theorem log_rank_total (m : Term) : Total («log_rank/1» m) := by
  unfold «log_rank/1»
  read; read
  tbind
  simp

open Elixir.Vsr.Replica in
theorem best_ranked (depth : Nat) {S : Term → Prop} (agreeing : Agreeing S) (first : Term) (rest : List Term)
    (within : ∀ m ∈ first :: rest, S m) :
    Returns (Ranked (first :: rest)) («best_do_view_change/1» (disp depth) (Term.list (first :: rest))) := by
  unfold «best_do_view_change/1»
  simp only [Term.list, Except.pure_eq_ok, Except.ok_bind]
  have reduced := reduce_list_ind (disp depth) (fun done b => done <+: rest → Ranked (first :: done) b)
    (Term.function false "Elixir.Vsr.Replica" "-best_do_view_change/1-fun-0-" 2 #[]) ?_ rest first ?_
  · exact reduced.mono fun b holds => holds (List.prefix_refl rest)
  · intro done x b ranked
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-best_do_view_change/1-fun-0-/2».pure]
    unfold «-best_do_view_change/1-fun-0-/2»
    by_cases pre : done ++ [x] <+: rest
    · have x_mem : x ∈ rest := pre.subset (by simp)
      obtain ⟨a, l, c, info, mem, top⟩ := ranked ((List.prefix_append done [x]).trans pre)
      obtain ⟨a', l', c', info'⟩ := agreeing.dvc x (within x (by simp [x_mem]))
      simp only [log_rank_eq info, log_rank_eq info', Except.ok_bind, rank_gt]
      by_cases higher : a < a' ∨ a = a' ∧ (l.length : Int) < l'.length
      · simp only [higher, if_true, Term.true, Returns_pure]
        intro _
        refine ⟨a', l', c', info', by simp, ?_⟩
        intro m member a'' l'' c'' info''
        simp only [List.cons_append, List.mem_cons, List.mem_append, List.mem_singleton, List.not_mem_nil, or_false] at member
        rcases member with rfl | member | rfl
        · rcases top _ (by simp) a'' l'' c'' info'' with lt | ⟨rfl, le⟩ <;> omega
        · rcases top _ (by simp [member]) a'' l'' c'' info'' with lt | ⟨rfl, le⟩ <;> omega
        · obtain ⟨rfl, rfl, rfl⟩ := info''.unique info'
          omega
      · simp only [higher, if_false, Term.false, Returns_pure]
        intro _
        refine ⟨a, l, c, info, ?_, ?_⟩
        · simp only [List.cons_append, List.mem_cons, List.mem_append] at mem ⊢
          rcases mem with h | h
          · exact .inl h
          · exact .inr (.inl h)
        intro m member a'' l'' c'' info''
        simp only [List.cons_append, List.mem_cons, List.mem_append, List.mem_singleton, List.not_mem_nil, or_false] at member
        rcases member with rfl | member | rfl
        · exact top _ (by simp) a'' l'' c'' info''
        · exact top _ (by simp [member]) a'' l'' c'' info''
        · obtain ⟨rfl, rfl, rfl⟩ := info''.unique info'
          omega
    · refine (?_ : Total _).mono fun _ _ h => absurd h pre
      refine Returns.bind (log_rank_total x) fun _ _ => Returns.bind (log_rank_total b) fun _ _ => ?_
      tbind
      split <;> simp
  · intro _
    obtain ⟨a, l, c, info⟩ := agreeing.dvc first (within first (by simp))
    refine ⟨a, l, c, info, by simp, ?_⟩
    intro m member a' l' c' info'
    simp only [List.mem_singleton] at member
    subst member
    obtain ⟨rfl, rfl, rfl⟩ := info'.unique info
    exact .inr ⟨rfl, Nat.le_refl _⟩

/-- The highest commit-number of the messages `done`, or 0. -/
def Highest (done : List Term) (acc : Term) : Prop :=
  ∃ k, acc = .integer k ∧ (k = 0 ∨ ∃ m ∈ done, ∃ a l, Info m a l k)

open Elixir.Vsr.Replica in
theorem highest_commit (depth : Nat) {S : Term → Prop} (agreeing : Agreeing S) (ms : List Term)
    (within : ∀ m ∈ ms, S m) :
    Returns (Highest ms) (Elixir.Enum.«reduce/3» (disp depth) (Term.list ms) (.integer 0)
      (Term.function false "Elixir.Vsr.Replica" "-maybe_start_view/1-fun-0-" 2 #[])) := by
  have reduced := reduce_list_ind (disp depth) (fun done acc => done <+: ms → Highest done acc)
    (Term.function false "Elixir.Vsr.Replica" "-maybe_start_view/1-fun-0-" 2 #[]) ?_ ms (.integer 0) ?_
  · exact reduced.mono fun _ holds => holds (List.prefix_refl ms)
  · intro done x acc highest
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-maybe_start_view/1-fun-0-/2».pure]
    unfold «-maybe_start_view/1-fun-0-/2»
    by_cases pre : done ++ [x] <+: ms
    · have x_mem : x ∈ ms := pre.subset (by simp)
      obtain ⟨k, rfl, which⟩ := highest ((List.prefix_append done [x]).trans pre)
      obtain ⟨a, l, c, info⟩ := agreeing.dvc x (within x x_mem)
      simp only [info.2.2.1, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«max/2_integers», Returns_ok]
      intro _
      refine ⟨_, rfl, ?_⟩
      by_cases bigger : k ≤ c
      · rw [Int.max_eq_left bigger]
        exact .inr ⟨x, by simp, a, l, info⟩
      · rw [Int.max_eq_right (by omega)]
        rcases which with zero | ⟨m, member, a', l', info'⟩
        · exact .inl zero
        · exact .inr ⟨m, by simp [member], a', l', info'⟩
    · refine (?_ : Total _).mono fun _ _ h => absurd h pre
      read
      simp [Erlang.erlang.«max/2»]
  · intro _
    exact ⟨0, rfl, .inl rfl⟩

/-- The values of a map, as `maps:values/1` lists them. -/
abbrev values (D : List (Term × Term)) : List Term := (Term.mapEntries D).map Prod.snd

theorem lookup_mem_values {D : List (Term × Term)} {k y : Term} (found : Term.mapLookup D k = some y) :
    y ∈ values D := by
  rw [← Term.mapLookup_mapEntries] at found
  unfold Term.mapLookup at found
  obtain ⟨e, hit, rfl⟩ := Option.map_eq_some_iff.mp found
  exact List.mem_map.mpr ⟨e, List.mem_of_find?_eq_some hit, rfl⟩

open Elixir.Vsr.Replica in
theorem maybe_start_view_weak (depth : Nat) {r : Term} {L : List Term} {O C : Int}
    (base : Base r L O (.integer C)) (good : Good L O C) {N : Term} (node : Bound "node_id" r N)
    {D : List (Term × Term)} (dvcs : Bound "do_view_changes" r (.map D)) {S : Term → Prop}
    (agreeing : Agreeing S) (within : ∀ m ∈ values D, S m)
    (own : ∀ y, Term.mapLookup D N = some y → Bound "commit_number" y (.integer C)) :
    Returns Weak («maybe_start_view/1» (disp (depth + 2)) r) := by
  have weak := Weak.of_base_good base good
  obtain ⟨length, nonneg, le⟩ := good
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨n, cluster, one⟩ := base.cluster
  unfold «maybe_start_view/1»
  simp only [dvcs, cluster, Erlang.maps.«values/1», Erlang.erlang.«length/1_list», Except.pure_eq_ok,
    Except.ok_bind, Erlang.erlang.«-/2_integers»]
  rw [Erlang.erlang.«div/2_nonneg» _ _ (by omega) (by decide)]
  simp only [Except.ok_bind]
  simp only [Erlang.erlang.«>/2_integers», node, dvcs, Except.pure_eq_ok, Except.ok_bind,
    Erlang.erlang.«is_map_key/2», Except.andAlso_eq]
  cases hfound : Term.mapLookup D N with
  | none =>
    simp only [Option.isSome_none, Bool.false_eq_true, if_false]
    split <;> (try split) <;> simp_all [Except.guard_ok]
  | some y =>
    simp only [Option.isSome_some, if_true]
    have found := hfound
    by_cases enough : (n - 1) / 2 < ((values D).length : Int)
    rotate_left
    · simp only [enough, if_false, Term.false, Except.ok_bind, Except.guard_ok]
      try simpa using weak
    simp only [enough, if_true, Term.true, Except.ok_bind, Except.guard_ok]
    split
    · rename_i member
      simp [Term.isMember] at member
    · clear hfound
      have y_mem := lookup_mem_values found
      obtain ⟨ay, ly, cy, infoy⟩ := agreeing.dvc y (within y y_mem)
      have hcy : cy = C := by
        have := infoy.2.2.1.unique (own y found); simpa using this
      subst hcy
      obtain ⟨first, rest, split_eq⟩ : ∃ first rest, values D = first :: rest := by
        cases h : values D with
        | nil => simp [h] at y_mem
        | cons first rest => exact ⟨first, rest, rfl⟩
      simp only [values] at split_eq y_mem within ⊢
      rw [split_eq] at y_mem within ⊢
      refine Returns.bind (best_ranked _ agreeing first rest within) fun best ranked => ?_
      refine Returns.bind (highest_commit _ agreeing _ within) fun k highest => ?_
      obtain ⟨ab, lb, cb, infob, -⟩ := id ranked
      obtain ⟨k, rfl, which⟩ := highest
      have C_le : cy ≤ (lb.length : Int) := ranked.covers agreeing within infob y_mem infoy
      have k_le : k ≤ (lb.length : Int) := by
        rcases which with rfl | ⟨m, member, am, lm, infom⟩
        · omega
        · exact ranked.covers agreeing within infob member infom
      simp only [infob.2.1, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«length/1_list»]
      read
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
      refine Returns.bind (Q := (Base · L (lb.length : Int) (.integer cy))) ?_ fun _ base => ?_
      · upd update_op_base _ base
        upd_other
        upd_other
        upd update_dvcs_base [] base
        exact update_votes_base [] base
      refine Returns.bind (replace_log_base base lb) fun _ base => ?_
      refine Returns.bind (rebuild_client_table_base _ base nonneg) fun _ base => ?_
      unfold «apply_committed_operations/2»
      refine Returns.bind (apply_committed_base depth base _ _) fun _ started => ?_
      have weak1 := weak_of_committed C_le k_le started
      obtain ⟨L', c, base', le'⟩ := weak1
      obtain ⟨_, rfl⟩ := base'.map
      read; read; read; read
      refine Returns.bind (broadcast_base _ base' _) fun _ base' => ?_
      refine Returns.bind (reset_timer_base _ base') fun _ base' => ?_
      exact (emit_base base' _).mono fun _ b => ⟨L', c, b, le'⟩

/-- DO-VIEW-CHANGEs held in a map: each from `S`, and the replica `N`'s own
reporting commit-number `C`. -/
def HeldIn (S : Term → Prop) (N : Term) (C : Int) (D : List (Term × Term)) : Prop :=
  (∀ m ∈ values D, S m) ∧ ∀ y, Term.mapLookup D N = some y → Bound "commit_number" y (.integer C)

theorem equal_of_exact {a b : Term} (exact : Term.compareExact (Term.fuel b a) b a = .eq) :
    Erlang.erlang.«==/2» a b = .ok Term.true := by
  have symm := Term.compareExact_eq_symm exact
  have := Term.compare_eq_of_compareExact_eq a b symm
  simp [Erlang.erlang.«==/2», (Term.equal_iff _ a b).mpr this, this]

theorem put_new_held {S : Term → Prop} {N : Term} {C : Int} {D : List (Term × Term)} (held : HeldIn S N C D)
    {F e : Term} (arriving : S e)
    (own : Erlang.erlang.«==/2» F N = .ok Term.true → Bound "commit_number" e (.integer C)) :
    Returns (fun t => ∃ D', t = .map D' ∧ HeldIn S N C D') (Elixir.Map.«put_new/3» (.map D) F e) := by
  unfold Elixir.Map.«put_new/3»
  dsimp only
  split
  · simpa using held
  · simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, Erlang.maps.«put/3», Returns_ok]
    refine ⟨_, rfl, ?_, ?_⟩
    · intro m member
      obtain ⟨entry, entry_mem, rfl⟩ := List.mem_map.mp member
      have found := Term.mapLookup_of_mem_mapEntries entry_mem
      rw [Term.mapLookup_mapPut] at found
      split at found
      · cases found; exact arriving
      · exact held.1 _ (lookup_mem_values found)
    · intro y found
      rw [Term.mapLookup_mapPut] at found
      split at found
      · rename_i same
        cases found
        exact own (equal_of_exact same)
      · exact held.2 y found

open Elixir.Vsr.Replica in
theorem do_view_change_impl_weak (depth : Nat) {v : Term} {L : List Term} {O C : Int}
    (base : Base v L O (.integer C)) (good : Good L O C) {N : Term} (node : Bound "node_id" v N)
    {D0 : List (Term × Term)} (dvcs0 : Bound "do_view_changes" v (.map D0)) {S : Term → Prop}
    (agreeing : Agreeing S) (held : HeldIn S N C D0) {e : Term} (arriving : S e)
    (own : ∀ F, Bound "from" e F → Erlang.erlang.«==/2» F N = .ok Term.true →
      Bound "commit_number" e (.integer C)) :
    Returns Weak («do_view_change_impl/2» (disp (depth + 2)) e v) := by
  obtain ⟨entries, rfl⟩ := base.map
  unfold «do_view_change_impl/2»
  dsimp only
  split
  · read; read
    refine Returns.bind (Q := fun cur => BasePin L O (.integer C) "node_id" N cur ∧
      ∃ D, Bound "do_view_changes" cur (.map D) ∧ HeldIn S N C D) ?_ fun cur current => ?_
    · tbind
      split
      · exact Returns_pure.mpr ⟨⟨base, node⟩, D0, dvcs0, held⟩
      · read
        refine (start_view_change_basepin _ ⟨base, node⟩ _).mono fun _ ⟨pinned, empty⟩ => ?_
        exact ⟨pinned, [], empty, by simp [HeldIn, values, Term.mapLookup]⟩
      · simp
    obtain ⟨⟨base', node'⟩, D, dvcs', held'⟩ := current
    obtain ⟨entries', rfl⟩ := base'.map
    read; read
    refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
    · refine andAlso_total _ (andAlso_total _ (by total) ?_) (primary?_total _ base')
      read
      total
    simp only [Except.guard_ok]
    split
    · simpa using Weak.of_base_good base' good
    · simp only [dvcs', Except.pure_eq_ok, Except.ok_bind]
      split
      · rename_i F from_bound
        simp only [Except.pure_eq_ok, Except.ok_bind]
        refine Returns.bind (put_new_held held' arriving (own F from_bound)) fun t ⟨D', ht, held''⟩ => ?_
        subst ht
        simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound dvcs', Except.ok_bind]
        exact maybe_start_view_weak depth (base'.put_dvcs D') good (node'.put (by decide)) Bound.put_same
          agreeing held''.1 held''.2
      · refine Returns.bind (Q := fun _ => False) ?_ fun _ h => h.elim
        fallback
  · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
