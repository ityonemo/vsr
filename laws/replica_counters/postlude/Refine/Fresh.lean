module

public import Refine.Main

@[expose] public section

/-! A replica as a server first starts it holds of the model's initial
state. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

variable {c : Vrr.Config}

theorem bind_ok {α β ε : Type} {x : Except ε α} {f : α → Except ε β} {v : β} (h : (x >>= f) = .ok v) :
    ∃ a, x = .ok a ∧ f a = .ok v := by
  cases x with
  | error e => exact absurd h (by simp [bind, Except.bind])
  | ok a => exact ⟨a, rfl, h⟩

theorem delete_shape {S x R : Term} (h : Elixir.MapSet.«delete/2» S x = .ok R) :
    ∃ M, Term.getMapKeys [.atom "__struct__", .atom "map"] R = [.atom "Elixir.MapSet", .map M] := by
  unfold Elixir.MapSet.«delete/2» at h
  dsimp only at h
  split at h
  · rename_i set matched
    obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons matched
    have hs : Term.mapLookup E (.atom "map") = some set := found (.atom "map", set) (by simp)
    have hm : Term.mapLookup E (.atom "__struct__") = some (.atom "Elixir.MapSet") :=
      found (.atom "__struct__", .atom "Elixir.MapSet") (by simp)
    unfold Erlang.sets.«del_element/2» at h
    split at h
    · rename_i es
      simp only [Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true] at h
      rcases update_cases (.atom "map") (.map (es.filter fun entry => !Term.equalExact (x.fuel entry.fst) x entry.fst)) E
        with updated | ⟨e, raised, -⟩
      · rw [updated] at h
        cases h
        refine ⟨es.filter fun entry => !Term.equalExact (x.fuel entry.fst) x entry.fst, ?_⟩
        rw [Term.getMapKeys_map]
        simp [Term.mapLookup_mapPut, hm]
      · rw [raised] at h; cases h
    · simp at h
  · simp at h

theorem update_ok {k y v : Term} {E : List (Term × Term)} (h : Erlang.maps.«update/3» k y (.map E) = .ok v) :
    v = .map (Term.mapPut k y E) := by
  rcases update_cases k y E with updated | ⟨e, raised, -⟩
  · rw [updated] at h; cases h; rfl
  · rw [raised] at h; cases h

theorem update_bind_ok {k y v : Term} {E : List (Term × Term)} {f : Term → Except Exception Term}
    (h : (Erlang.maps.«update/3» k y (.map E) >>= f) = .ok v) : f (.map (Term.mapPut k y E)) = .ok v := by
  obtain ⟨a, ha, h⟩ := bind_ok h
  rw [update_ok ha] at h; exact h

/-- The fields of a new `Vsr.Replica` of `Vsr.LawKv`, as its struct sets them. -/
def freshFields : List (Term × Term) :=
  [(.atom "__struct__", .atom "Elixir.Vsr.Replica"), (.atom "client_table", .map []),
    (.atom "cluster_size", .atom "nil"), (.atom "commit_number", .integer 0),
    (.atom "do_view_change_sent", .atom "false"), (.atom "do_view_changes", .map []),
    (.atom "effects", .nil), (.atom "inner", .atom "nil"),
    (.atom "last_normal_view", .integer 0), (.atom "log", .nil),
    (.atom "log_write", .atom "nil"), (.atom "node_id", .atom "nil"),
    (.atom "op_number", .integer 0), (.atom "prepare_oks", .map []),
    (.atom "replicas", .map [(.atom "__struct__", .atom "Elixir.MapSet"), (.atom "map", .map [])]),
    (.atom "start_view_changes", .nil), (.atom "status", .atom "uninitialized"),
    (.atom "view_number", .integer 0), (.atom "module", .atom "Elixir.Vsr.LawKv")]

/-- The struct `new/3` returns, configured as `node` of a group `R` of `n`. -/
def newMap (node R n : Term) : List (Term × Term) :=
  Term.mapPut (.atom "status") (.atom "normal") (Term.mapPut (.atom "cluster_size") n
    (Term.mapPut (.atom "replicas") R (Term.mapPut (.atom "node_id") node freshFields)))

/-- `newMap` with the state machine put in, as `VsrServer.init/1` puts it in
before it restores the replica. -/
def bootMap (node R n : Term) : List (Term × Term) := Term.mapPut (.atom "inner") kv0 (newMap node R n)

/-- What `fresh/3` returns: `bootMap` with an empty log. -/
def freshMap (node R n : Term) : List (Term × Term) := Term.mapPut (.atom "log") .nil (bootMap node R n)

/-- The keys `bootMap` sets over `freshFields`. -/
def bootKeys : List String := ["inner", "status", "cluster_size", "replicas", "node_id"]

theorem bootMap_bound {node R n : Term} {k : String} {x : Term} (h : Bound k (.map freshFields) x)
    (ne : k ∉ bootKeys) : Bound k (.map (bootMap node R n)) x := by
  simp only [bootKeys, List.mem_cons, List.not_mem_nil, or_false, not_or] at ne
  simp only [bootMap, newMap]
  exact ((((h.put (Ne.symm ne.2.2.2.2)).put (Ne.symm ne.2.2.2.1)).put (Ne.symm ne.2.2.1)).put
    (Ne.symm ne.2.1)).put (Ne.symm ne.1)

theorem freshMap_bound {node R n : Term} {k : String} {x : Term} (h : Bound k (.map freshFields) x)
    (ne : k ∉ "log" :: bootKeys) : Bound k (.map (freshMap node R n)) x := by
  simp only [List.mem_cons, not_or] at ne
  exact (bootMap_bound h ne.2).put (Ne.symm ne.1)

open Elixir.Vsr.Replica in
/-- What `new/3` returns: the struct of `Vsr.LawKv`, configured. -/
theorem new_shape (depth : Nat) {node reps size r : Term}
    (new₀ : «new/3» (disp (depth + 2)) (.atom "Elixir.Vsr.LawKv") (.tuple #[node, reps, size]) .nil = .ok r) :
    ∃ R M n, Term.getMapKeys [.atom "__struct__", .atom "map"] R = [.atom "Elixir.MapSet", .map M] ∧
      r = .map (newMap node R n) := by
  unfold «new/3» at new₀
  simp only [Except.pure_eq_ok, Except.ok_bind] at new₀
  obtain ⟨r₂, c₀, new⟩ := bind_ok new₀
  clear new₀
  unfold «configure_cluster/2» at c₀
  dsimp only at c₀
  unfold «configure/4» at c₀
  obtain ⟨S, -, c₁⟩ := bind_ok c₀
  clear c₀
  obtain ⟨R, deleted, c₂⟩ := bind_ok c₁
  clear c₁
  obtain ⟨n, -, c₃⟩ := bind_ok c₂
  clear c₂
  obtain ⟨M, shape⟩ := delete_shape deleted
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true] at c₃
  have c₄ := update_ok (update_bind_ok (update_bind_ok (update_bind_ok c₃)))
  clear c₃
  subst c₄
  obtain ⟨t, take, new'⟩ := bind_ok new
  clear new
  unfold Elixir.Keyword.«take/2» at take
  simp [Erlang.erlang.«is_list/1»] at take
  unfold Elixir.Keyword.«-take/2-lists^filter/1-/2» at take
  simp [Erlang.erlang.«is_function/2»] at take
  subst take
  unfold Elixir.Kernel.«struct!/2» at new'
  simp only [Except.pure_eq_ok, Except.ok_bind] at new'
  unfold Elixir.Kernel.«struct/3» at new'
  simp only [disp, Dispatcher.ofTable, Dispatcher.step] at new'
  have struct : Bound "__struct__" (.map (newMap node R n)) (.atom "Elixir.Vsr.Replica") := by
    simp only [newMap]
    repeat (refine Bound.put ?_ (by decide))
    rfl
  split at new'
  · rename_i a h
    have ha : a = .atom "Elixir.Vsr.Replica" := by
      have := h.symm.trans struct; simpa using this
    subst ha
    simp only [Erlang.erlang.«is_atom/1», Except.guard_ok, Term.true] at new'
    cases new'
    exact ⟨R, M, n, shape, rfl⟩
  · rename_i h
    exact absurd struct (h _)

open Elixir.Vsr.Replica in
/-- What `reboot/5` restores: the new replica, configured, with the state
machine put in. -/
theorem boot_shape (depth : Nat) {node reps size l D r : Term}
    (rebooted : Elixir.Vsr.Laws.ReplicaProperties.«reboot/5» (disp (depth + 2)) node reps size l D = .ok r) :
    ∃ R M n, Term.getMapKeys [.atom "__struct__", .atom "map"] R = [.atom "Elixir.MapSet", .map M] ∧
      ∀ l' D', Elixir.Vsr.Laws.ReplicaProperties.«reboot/5» (disp (depth + 2)) node reps size l' D' =
        «restore/3» (disp (depth + 2)) (.map (bootMap node R n)) l' D' := by
  have h := rebooted
  unfold Elixir.Vsr.Laws.ReplicaProperties.«reboot/5» at h
  obtain ⟨N, new₀, rest⟩ := bind_ok h
  obtain ⟨R, M, n, shape, rfl⟩ := new_shape depth new₀
  obtain ⟨N', put, -⟩ := bind_ok rest
  have put' := put
  unfold «put_inner/2» at put'
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true] at put'
  obtain rfl := update_ok put'
  refine ⟨R, M, n, shape, fun l' D' => ?_⟩
  unfold Elixir.Vsr.Laws.ReplicaProperties.«reboot/5»
  simp only [new₀, put, Except.ok_bind]
  rfl

open Elixir.Vsr.Replica in
/-- What `fresh/3` returns: the new replica, configured, with the state
machine and an empty log. -/
theorem fresh_shape (depth : Nat) {node reps size r : Term}
    (fresh : Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) node reps size = .ok r) :
    ∃ R M n, Term.getMapKeys [.atom "__struct__", .atom "map"] R = [.atom "Elixir.MapSet", .map M] ∧
      r = .map (freshMap node R n) := by
  unfold Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» at fresh
  obtain ⟨R, M, n, shape, eq⟩ := boot_shape depth fresh
  have restored := fresh
  rw [eq] at restored
  unfold «restore/3» at restored
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true] at restored
  exact ⟨R, M, n, shape, update_ok restored⟩

/-- The durable fields of `ps` are as a replica begins, and its log is empty. -/
def InitialProc (ps : Vrr.ProcState Term) : Prop :=
  ps.viewNum = 0 ∧ ps.status = .normal ∧ ps.log = [] ∧ ps.commitNum = 0 ∧ ps.lastNormalView = 0 ∧
    ps.dvcSent = false

theorem InitialProc.of_init {s : Vrr.Sys c Term} (init : Vrr.Init s) (p : Vrr.Replica c) :
    InitialProc (s.procs p) := by
  rw [init.2]; simp [InitialProc, Vrr.initProc]

/-- A replica as a server first starts it (`VsrServer.init/1`, with an empty
disk) holds of the model's initial state, if it names the others as the
model does. -/
theorem fresh_holds (depth : Nat) {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {s : Vrr.Sys c Term}
    {node reps size r : Term} (initial : InitialProc (s.procs p))
    (fresh : Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) node reps size = .ok r)
    (named : Named (disp (depth + 2)) ids p r) : Holds (disp (depth + 2)) ids p r s := by
  obtain ⟨R, M, n, shape, rfl⟩ := fresh_shape depth fresh
  obtain ⟨hv, hs, hl, hc, hn, hd⟩ := initial
  have key : ∀ (k : String) (x : Term), Bound k (.map freshFields) x → k ∉ "log" :: bootKeys →
      Bound k (.map (freshMap node R n)) x := fun _ _ h ne => freshMap_bound h ne
  have log : Bound "log" (.map (freshMap node R n)) (Term.list []) := by
    simp only [freshMap]; exact Bound.put_same
  have status : Bound "status" (.map (freshMap node R n)) (statusTerm .normal) := by
    simp only [freshMap, bootMap, newMap]; exact (Bound.put_same.put (by decide)).put (by decide)
  have replicas : Bound "replicas" (.map (freshMap node R n)) R := by
    simp only [freshMap, bootMap, newMap]
    exact (((Bound.put_same.put (by decide)).put (by decide)).put (by decide)).put (by decide)
  have size := named.size
  have abs : Abs (.map (freshMap node R n)) (s.procs p) := by
    refine ⟨?_, by rw [hs]; exact status, by simp [hs], ⟨[], log, by rw [hl]; trivial⟩, ?_, ?_, ?_, ?_,
      ⟨[], [], key _ _ rfl (by decide), log, by simp [TableOk, Term.mapLookup]⟩,
      ⟨[], kv0, key _ _ rfl (by decide), ?_, by simp [Vrr.committed, hl]; exact .nil kv0, by simp⟩⟩
    · rw [hv]; exact key _ _ rfl (by decide)
    · rw [hc]; exact key _ _ rfl (by decide)
    · rw [hn]; exact key _ _ rfl (by decide)
    · rw [hd]; exact key _ _ rfl (by decide)
    · rw [hl]; exact key _ _ rfl (by decide)
    · simp only [freshMap, bootMap]; exact Bound.put_same.put (by decide)
  refine ⟨abs, Mem.empty s (key _ _ rfl (by decide)) (key _ _ rfl (by decide)) (key _ _ rfl (by decide)), named,
    ⟨[], 0, key _ _ rfl (by decide), log, key _ _ rfl (by decide), key _ _ rfl (by decide), ⟨[], key _ _ rfl (by decide)⟩,
      key _ _ rfl (by decide), ⟨c.n, size, by have := c.n_pos; omega⟩, ⟨[], key _ _ rfl (by decide)⟩,
      ⟨[], key _ _ rfl (by decide)⟩, ⟨R, M, replicas, shape⟩, ⟨[], key _ _ rfl (by decide)⟩⟩,
    key _ _ rfl (by decide), key _ _ rfl (by decide)⟩

theorem returns_of {P : Term → Prop} {x : Except Exception Term} (total : Returns (fun _ => True) x)
    (ok : ∀ v, x = .ok v → P v) : Returns P x := by
  cases h : x with
  | ok v => rw [Returns_ok]; exact ok v h
  | error e => rw [h, Returns_error] at total; rw [Returns_error]; exact total

theorem mapset_new_list (d : Dispatcher) {reps : Term} (list : Erlang.erlang.«is_list/1» reps = .ok Term.true) :
    Returns (fun S => ∃ es, S = .map [(.atom "__struct__", .atom "Elixir.MapSet"), (.atom "map", .map es)])
      (Elixir.MapSet.«new/1» d reps) := by
  have notMap : Term.getMapKeys [.atom "__struct__"] reps = [] := by
    cases reps <;> simp_all [Term.getMapKeys, Erlang.erlang.«is_list/1»]
  have toList : Elixir.Enum.«to_list/1» d reps = .ok reps := by
    unfold Elixir.Enum.«to_list/1»
    simp [list, Term.true]
  unfold Elixir.MapSet.«new/1»
  simp only [notMap, toList, Except.ok_bind]
  unfold Erlang.sets.«from_list/2» Erlang.sets.«from_list/1»
  split
  · simp
  · simp

open Elixir.Vsr.Replica in
theorem configure_returns (d : Dispatcher) {node reps size : Term}
    (list : Erlang.erlang.«is_list/1» reps = .ok Term.true) :
    Returns (fun v => ∃ E, v = .map E ∧ Bound "__struct__" v (.atom "Elixir.Vsr.Replica"))
      («configure/4» d (.map freshFields) node reps size) := by
  unfold «configure/4»
  refine Returns.bind (mapset_new_list d list) fun S ⟨es, hS⟩ => ?_
  subst hS
  have deleted : Elixir.MapSet.«delete/2» (.map [(.atom "__struct__", .atom "Elixir.MapSet"), (.atom "map", .map es)])
      node = .ok (.map (Term.mapPut (.atom "map")
        (.map (es.filter fun entry => !Term.equalExact (node.fuel entry.fst) node entry.fst))
        [(.atom "__struct__", .atom "Elixir.MapSet"), (.atom "map", .map es)])) := by
    unfold Elixir.MapSet.«delete/2»
    simp [Term.getMapKeys_map, Term.mapLookup, Erlang.sets.«del_element/2», Erlang.erlang.«is_map/1»,
      Erlang.maps.«update/3»]
  simp only [deleted, Except.ok_bind]
  refine Returns.bind (Q := fun _ => True) ?_ fun n _ => ?_
  · simp only [Except.guard_ok]
    split
    · have hm : Term.mapLookup [(.atom "__struct__", .atom "Elixir.MapSet"), (.atom "map", .map es)]
          (.atom "__struct__") = some (.atom "Elixir.MapSet") := rfl
      have shape : Term.getMapKeys [.atom "__struct__", .atom "map"] (.map (Term.mapPut (.atom "map")
          (.map (es.filter fun entry => !Term.equalExact (node.fuel entry.fst) node entry.fst))
          [(.atom "__struct__", .atom "Elixir.MapSet"), (.atom "map", .map es)])) =
          [.atom "Elixir.MapSet",
            .map (es.filter fun entry => !Term.equalExact (node.fuel entry.fst) node entry.fst)] := by
        rw [Term.getMapKeys_map]; simp [Term.mapLookup_mapPut, hm]
      unfold Elixir.MapSet.«size/1»
      simp only [shape]
      simp [Erlang.sets.«size/1»]
    · simp
  · simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
    refine update_then (update_then (update_then (update_returns ⟨_, rfl, ?_⟩)))
    repeat (refine Bound.put ?_ (by decide))
    rfl

open Elixir.Vsr.Replica in
/-- `fresh/3` returns, or raises without running out of depth. -/
theorem fresh_total (depth : Nat) {node reps size : Term} (list : Erlang.erlang.«is_list/1» reps = .ok Term.true) :
    Returns (fun _ => True) (Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) node reps size) := by
  unfold Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» Elixir.Vsr.Laws.ReplicaProperties.«reboot/5» «new/3»
  simp only [Except.pure_eq_ok, Except.ok_bind]
  refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
  · refine Returns.bind (Q := fun v => ∃ E, v = .map E ∧ Bound "__struct__" v (.atom "Elixir.Vsr.Replica"))
      ?_ fun r₂ ⟨E, hE, struct⟩ => ?_
    · unfold «configure_cluster/2»
      exact configure_returns _ list
    subst hE
    have take : Elixir.Keyword.«take/2» (disp (depth + 2)) Term.nil (Term.list [.atom "view_number",
        .atom "op_number", .atom "commit_number", .atom "last_normal_view", .atom "status"]) = .ok .nil := by
      unfold Elixir.Keyword.«take/2»
      simp [Erlang.erlang.«is_list/1»]
      unfold Elixir.Keyword.«-take/2-lists^filter/1-/2»
      simp [Erlang.erlang.«is_function/2»]
    rw [take, Except.ok_bind]
    unfold Elixir.Kernel.«struct!/2»
    simp only [Except.pure_eq_ok, Except.ok_bind]
    unfold Elixir.Kernel.«struct/3»
    simp only [disp, Dispatcher.ofTable, Dispatcher.step]
    split
    · rename_i a h
      have ha : a = .atom "Elixir.Vsr.Replica" := by
        have := h.symm.trans struct; simpa using this
      subst ha
      simp [Erlang.erlang.«is_atom/1»]
    · rename_i h
      exact absurd struct (h _)
  · rename_i r₁ _
    cases r₁ with
    | map E =>
      unfold «put_inner/2» «restore/3»
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
      refine update_then ?_
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
      exact update_returns trivial
    | _ => simp [«put_inner/2», Erlang.erlang.«is_map/1», Term.false, Returns_error]

/-- A replica `fresh/3` returns has consistent counters. -/
theorem fresh_final (depth : Nat) {node reps size r : Term}
    (fresh : Elixir.Vsr.Laws.ReplicaProperties.«fresh/3» (disp (depth + 2)) node reps size = .ok r) : Final r := by
  obtain ⟨R, M, n, -, rfl⟩ := fresh_shape depth fresh
  have key : ∀ (k : String) (x : Term), Bound k (.map freshFields) x → k ∉ "log" :: bootKeys →
      Bound k (.map (freshMap node R n)) x := fun _ _ h ne => freshMap_bound h ne
  exact ⟨key _ _ rfl (by decide), ⟨[], .integer 0, Bound.put_same, key _ _ rfl (by decide), key _ _ rfl (by decide),
    by simp [Erlang.erlang.«=</2», Term.true]⟩, ⟨[], key _ _ rfl (by decide)⟩⟩

open Elixir.Vsr.Laws.ReplicaProperties in
theorem consistent_of_returns {d : Dispatcher} {node reps size : Term}
    (returns : Returns (fun r => «counters_consistent?/1» r = .ok (.atom "true")) («fresh/3» d node reps size)) :
    «fresh_consistent?/3» d node reps size = .ok Term.true := by
  unfold «fresh_consistent?/3» «safe_fresh/3»
  cases h : «fresh/3» d node reps size with
  | error e =>
    rw [h, Returns_error] at returns
    simp only [Except.error_bind]
    rw [Except.tryWith_error _ _ _ returns]
    rfl
  | ok v =>
    rw [h, Returns_ok] at returns
    simpa using returns

/-- The law `fresh_counters`: a replica as a server first starts it has
consistent counters, or the start raises. -/
theorem fresh_law (node reps size : Term) (requires : «fresh_counters:requires/3» node reps size = .ok Term.true) :
    ∃ bound : Nat, ∀ depth : Nat, bound ≤ depth →
      Lynx.apply «fresh_counters:ensures/3» Erlang.program.fun_table depth node reps size = .ok Term.true := by
  refine ⟨2, fun depth at_least => ?_⟩
  obtain ⟨k, rfl⟩ : ∃ k, depth = k + 2 := ⟨depth - 2, by omega⟩
  exact consistent_of_returns (returns_of (fresh_total k requires) fun _ h => counters_of_final (fresh_final k h))

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
