module

public import Counters.Dvc

@[expose] public section

/-! What `well_formed?/2` returning `true` says of a replica and an event. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

theorem andAlso_true {a b : Except Exception Term} {bad : Bool}
    (holds : Except.andAlso a b bad = .ok Term.true) : a = .ok Term.true ∧ b = .ok Term.true := by
  rw [Except.andAlso_eq] at holds
  cases a with
  | error e => simp at holds
  | ok x =>
    simp only [Except.ok_bind] at holds
    split at holds
    · exact ⟨rfl, holds⟩
    · simp [Term.true] at holds
    · simp at holds

theorem guard_true {c : Except Exception Term} {body next : Unit → Except Exception Term}
    (holds : Except.guard c body next = .ok Term.true) (fails : next () ≠ .ok Term.true) :
    c = .ok Term.true ∧ body () = .ok Term.true := by
  rw [Except.guard_eq] at holds
  cases c with
  | ok x =>
    simp only [Except.tryWith_ok] at holds
    split at holds
    · exact ⟨rfl, holds⟩
    · exact absurd holds fails
  | error e =>
    cases e with
    | exhausted => simp at holds
    | _ => rw [Except.tryWith_error _ _ _ (by simp)] at holds; exact absurd holds fails

theorem is_integer_true {x : Term} (holds : Erlang.erlang.«is_integer/1» x = .ok Term.true) :
    ∃ k, x = .integer k := by
  cases x <;> simp_all [Erlang.erlang.«is_integer/1», Term.true, Term.false]

theorem is_map_true {x : Term} (holds : Erlang.erlang.«is_map/1» x = .ok Term.true) :
    ∃ D, x = .map D := by
  cases x <;> simp_all [Erlang.erlang.«is_map/1», Term.true, Term.false]

theorem length_ok {x v : Term} (holds : Erlang.erlang.«length/1» x = .ok v) :
    ∃ l, x = Term.list l ∧ v = .integer l.length := by
  induction x generalizing v with
  | nil =>
    simp [Erlang.erlang.«length/1»] at holds
    exact ⟨[], rfl, by simp [holds]⟩
  | cons head tail _ ih =>
    simp only [Erlang.erlang.«length/1»] at holds
    cases rest : Erlang.erlang.«length/1» tail with
    | error e => simp [rest] at holds
    | ok w =>
      obtain ⟨l, rfl, rfl⟩ := ih rest
      simp only [rest, Except.ok_bind] at holds
      refine ⟨head :: l, rfl, ?_⟩
      simp at holds
      simp [← holds]
  | _ => simp [Erlang.erlang.«length/1»] at holds

theorem bound_iff {k : String} {E : List (Term × Term)} {x : Term} :
    Bound k (.map E) x ↔ Term.mapLookup E (.atom k) = some x := by
  unfold Bound
  rw [Term.getMapKeys_single]
  cases Term.mapLookup E (.atom k) <;> simp

open Elixir.Vsr.Laws.ReplicaProperties in
theorem decode_well_formed {r e : Term} (holds : «well_formed?/2» r e = .ok Term.true) :
    ∃ L O C N D0, (Bound "effects" r .nil → Base r L O (.integer C)) ∧ Good L O C ∧
      Bound "node_id" r N ∧ Bound "do_view_changes" r (.map D0) ∧ «event?/1» e = .ok Term.true ∧
      «do_view_changes_agree?/2» r e = .ok Term.true ∧ «own_do_view_change?/2» r e = .ok Term.true ∧
      «start_view_covers?/2» r e = .ok Term.true := by
  unfold «well_formed?/2» at holds
  dsimp only at holds
  split at holds
  · rename_i nd _ _ _ keys
    split at holds
    · rename_i set
      obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
      obtain ⟨E', hR, -, found'⟩ := Term.getMapKeys_eq_cons set
      obtain ⟨cond, body⟩ := guard_true holds (by simp)
      clear holds
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨len, hlen, cond⟩ := (Except.bind_eq_ok _ _ _).1 cond
      obtain ⟨L, hL, hlen'⟩ := length_ok hlen
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨op_int, cond⟩ := andAlso_true cond
      obtain ⟨O, hO⟩ := is_integer_true op_int
      obtain ⟨len2, hlen2, cond⟩ := (Except.bind_eq_ok _ _ _).1 cond
      obtain ⟨same, cond⟩ := andAlso_true cond
      obtain ⟨commit_int, cond⟩ := andAlso_true cond
      obtain ⟨C, hC⟩ := is_integer_true commit_int
      obtain ⟨nonneg, cond⟩ := andAlso_true cond
      obtain ⟨le, cond⟩ := andAlso_true cond
      obtain ⟨cluster_int, cond⟩ := andAlso_true cond
      obtain ⟨n, hn⟩ := is_integer_true cluster_int
      obtain ⟨one, cond⟩ := andAlso_true cond
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨len3, hlen3, cond⟩ := (Except.bind_eq_ok _ _ _).1 cond
      obtain ⟨S, hS, -⟩ := length_ok hlen3
      obtain ⟨-, cond⟩ := andAlso_true cond
      obtain ⟨table_map, cond⟩ := andAlso_true cond
      obtain ⟨T, hT⟩ := is_map_true table_map
      obtain ⟨set_map, dvcs_map⟩ := andAlso_true cond
      obtain ⟨M, hM⟩ := is_map_true set_map
      obtain ⟨D0, hD0⟩ := is_map_true dvcs_map
      subst hL hO hC hn hS hT hM hD0 hR
      simp only [Erlang.erlang.«length/1_list», Except.ok.injEq] at hlen2
      subst hlen2
      simp only [Erlang.erlang.«==/2_integers», Erlang.erlang.«>=/2_integers», Erlang.erlang.«=</2_integers»,
        Except.ok.injEq, ite_eq_left_iff] at same nonneg le one
      have no : Term.false ≠ Term.true := by simp [Term.true, Term.false]
      have same' : (L.length : Int) = O := Classical.byContradiction fun h => no (same h)
      have nonneg' : 0 ≤ C := Classical.byContradiction fun h => no (nonneg h)
      have le' : C ≤ O := Classical.byContradiction fun h => no (le h)
      have one' : 1 ≤ n := Classical.byContradiction fun h => no (one h)
      have bound : ∀ k x, (Term.atom k, x) ∈ _ → Bound k (.map E) x := fun k x member =>
        bound_iff.mpr (found _ member)
      refine ⟨L, O, C, nd, D0, fun effects => ⟨bound _ _ (by simp), bound _ _ (by simp), bound _ _ (by simp),
        bound _ _ (by simp), ⟨[], effects⟩, bound _ _ (by simp), ⟨n, bound _ _ (by simp), one'⟩,
        ⟨S, bound _ _ (by simp)⟩, ⟨T, bound _ _ (by simp)⟩, ⟨_, M, bound _ _ (by simp), set⟩,
        ⟨D0, bound _ _ (by simp)⟩⟩, ⟨same', nonneg', le'⟩, bound _ _ (by simp), bound _ _ (by simp), ?_⟩
      obtain ⟨body, covers⟩ := andAlso_true body
      obtain ⟨body, own⟩ := andAlso_true body
      obtain ⟨event, agree⟩ := andAlso_true body
      exact ⟨event, agree, own, covers⟩
    · simp at holds
  · simp at holds

@[simp] theorem is_integer_int (k : Int) : Erlang.erlang.«is_integer/1» (.integer k) = .ok Term.true := rfl

theorem integer_cases (x : Term) :
    (∃ k, x = .integer k) ∨ Erlang.erlang.«is_integer/1» x = .ok Term.false := by
  cases x <;> simp [Erlang.erlang.«is_integer/1»]

open Elixir.Vsr.Laws.ReplicaProperties in
theorem event_prepare {e : Term} (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.Prepare"))
    (holds : «event?/1» e = .ok Term.true) : «prepare?/1» e = .ok Term.true := by
  unfold Bound at struct
  unfold «event?/1» at holds
  simpa [struct] using holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem event_new_state {e : Term} (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.NewState"))
    (holds : «event?/1» e = .ok Term.true) : «new_state?/1» e = .ok Term.true := by
  unfold Bound at struct
  unfold «event?/1» at holds
  simpa [struct] using holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem event_start_view {e : Term} (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.StartView"))
    (holds : «event?/1» e = .ok Term.true) : «start_view?/1» e = .ok Term.true := by
  unfold Bound at struct
  unfold «event?/1» at holds
  simpa [struct] using holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem event_do_view_change {e : Term} (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.DoViewChange"))
    (holds : «event?/1» e = .ok Term.true) : «do_view_change?/1» e = .ok Term.true := by
  unfold Bound at struct
  unfold «event?/1» at holds
  simpa [struct] using holds

theorem is_list_list (l : List Term) : Erlang.erlang.«is_list/1» (Term.list l) = .ok Term.true := by
  cases l <;> rfl

open Elixir.Vsr.Laws.ReplicaProperties in
theorem logged_true {log c : Term} (holds : «logged?/2» log c = .ok Term.true) :
    ∃ l n, log = Term.list l ∧ c = .integer n ∧ 0 ≤ n ∧ n ≤ (l.length : Int) := by
  unfold «logged?/2» at holds
  obtain ⟨holds, le⟩ := andAlso_true holds
  obtain ⟨holds, nonneg⟩ := andAlso_true holds
  obtain ⟨holds, c_int⟩ := andAlso_true holds
  obtain ⟨-, holds⟩ := andAlso_true holds
  obtain ⟨len, hlen, -⟩ := (Except.bind_eq_ok _ _ _).1 holds
  obtain ⟨l, rfl, rfl⟩ := length_ok hlen
  obtain ⟨n, rfl⟩ := is_integer_true c_int
  simp only [Erlang.erlang.«length/1_list», Except.ok_bind, Erlang.erlang.«=</2_integers»,
    Erlang.erlang.«>=/2_integers», Except.ok.injEq] at le nonneg
  have no : Term.false ≠ Term.true := by simp [Term.true, Term.false]
  refine ⟨l, n, rfl, rfl, Classical.byContradiction fun h => no ?_, Classical.byContradiction fun h => no ?_⟩
  · simpa [h] using nonneg
  · simpa [h] using le

open Elixir.Vsr.Laws.ReplicaProperties in
theorem prepare_true {e : Term} (holds : «prepare?/1» e = .ok Term.true) :
    ∃ k, Bound "op_number" e (.integer k) := by
  unfold «prepare?/1» at holds
  dsimp only at holds
  split at holds
  · rename_i keys
    obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
    obtain ⟨holds, -⟩ := andAlso_true holds
    obtain ⟨-, op_int⟩ := andAlso_true holds
    obtain ⟨k, rfl⟩ := is_integer_true op_int
    exact ⟨k, bound_iff.mpr (found (.atom "op_number", .integer k) (by simp))⟩
  · simp at holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem new_state_true {e : Term} (holds : «new_state?/1» e = .ok Term.true) :
    ∃ k l, Bound "op_number" e (.integer k) ∧ Bound "log" e (Term.list l) := by
  unfold «new_state?/1» at holds
  dsimp only at holds
  split at holds
  · rename_i keys
    obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
    obtain ⟨ints, lst⟩ := andAlso_true holds
    obtain ⟨ints, -⟩ := andAlso_true ints
    obtain ⟨-, op_int⟩ := andAlso_true ints
    obtain ⟨k, rfl⟩ := is_integer_true op_int
    obtain ⟨-, lst⟩ := andAlso_true lst
    obtain ⟨len, hlen, -⟩ := (Except.bind_eq_ok _ _ _).1 lst
    obtain ⟨l, rfl, -⟩ := length_ok hlen
    exact ⟨k, l, bound_iff.mpr (found (.atom "op_number", .integer k) (by simp)),
      bound_iff.mpr (found (.atom "log", Term.list l) (by simp))⟩
  · simp at holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem start_view_true {e : Term} (holds : «start_view?/1» e = .ok Term.true) :
    ∃ l n, Bound "log" e (Term.list l) ∧ Bound "commit_number" e (.integer n) ∧ 0 ≤ n ∧ n ≤ (l.length : Int) := by
  unfold «start_view?/1» at holds
  dsimp only at holds
  split at holds
  · rename_i keys
    obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
    obtain ⟨-, holds⟩ := andAlso_true holds
    obtain ⟨l, n, hl, hn, nonneg, le⟩ := logged_true holds
    subst hl hn
    exact ⟨l, n, bound_iff.mpr (found (.atom "log", Term.list l) (by simp)),
      bound_iff.mpr (found (.atom "commit_number", .integer n) (by simp)), nonneg, le⟩
  · simp at holds

theorem le_of_true {a b : Int} (holds : Erlang.erlang.«=</2» (.integer a) (.integer b) = .ok Term.true) :
    a ≤ b := by
  rw [Erlang.erlang.«=</2_integers»] at holds
  by_cases h : a ≤ b
  · exact h
  · simp [h, Term.true, Term.false] at holds

theorem eq_of_true {a b : Int} (holds : Erlang.erlang.«==/2» (.integer a) (.integer b) = .ok Term.true) :
    a = b := by
  rw [Erlang.erlang.«==/2_integers»] at holds
  by_cases h : a = b
  · exact h
  · simp [h, Term.true, Term.false] at holds

/-- Single-key bindings give a map pattern's match. -/
theorem keys_of_bound {v : Term} {k : String} {x : Term} (bound : Bound k v x) :
    ∃ E, v = .map E ∧ Term.mapLookup E (.atom k) = some x := by
  obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons bound
  exact ⟨E, rfl, found (.atom k, x) (by simp)⟩

open Elixir.Vsr.Laws.ReplicaProperties in
theorem dvc_of_true {m : Term} (holds : «do_view_change?/1» m = .ok Term.true) : Dvc m := by
  unfold «do_view_change?/1» at holds
  dsimp only at holds
  split at holds
  · rename_i keys
    obtain ⟨E, rfl, -, found⟩ := Term.getMapKeys_eq_cons keys
    obtain ⟨ints, logged⟩ := andAlso_true holds
    obtain ⟨-, lnv_int⟩ := andAlso_true ints
    obtain ⟨a, ha⟩ := is_integer_true lnv_int
    obtain ⟨l, c, hl, hc, nonneg, le⟩ := logged_true logged
    subst ha hl hc
    exact ⟨a, l, c, bound_iff.mpr (found (.atom "last_normal_view", .integer a) (by simp)),
      bound_iff.mpr (found (.atom "log", Term.list l) (by simp)),
      bound_iff.mpr (found (.atom "commit_number", .integer c) (by simp)), nonneg, le⟩
  · simp [Term.true] at holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem all_dvc_true : ∀ (ms : List Term), «all_do_view_changes?/1» (Term.list ms) = .ok Term.true →
    ∀ m ∈ ms, Dvc m
  | [], _ => by simp
  | m :: rest, holds => by
    simp only [Term.list, «all_do_view_changes?/1»] at holds
    obtain ⟨first, others⟩ := andAlso_true holds
    intro o member
    rcases List.mem_cons.mp member with rfl | member
    · exact dvc_of_true first
    · exact all_dvc_true rest others o member

open Elixir.Vsr.Laws.ReplicaProperties in
theorem pairs_true (all : Term) : ∀ (ms : List Term), «pairs_agree?/2» (Term.list ms) all = .ok Term.true →
    ∀ m ∈ ms, «agrees_with_all?/2» m all = .ok Term.true
  | [], _ => by simp
  | m :: rest, holds => by
    simp only [Term.list, «pairs_agree?/2»] at holds
    obtain ⟨first, others⟩ := andAlso_true holds
    intro o member
    rcases List.mem_cons.mp member with rfl | member
    · exact first
    · exact pairs_true all rest others o member

open Elixir.Vsr.Laws.ReplicaProperties in
theorem agrees_true (m : Term) : ∀ (os : List Term), «agrees_with_all?/2» m (Term.list os) = .ok Term.true →
    ∀ o ∈ os, ∀ a l c a' l' c', Info m a l c → Info o a' l' c' → a' ≤ a ∨ c ≤ (l'.length : Int)
  | [], _ => by simp
  | o :: rest, holds => by
    simp only [Term.list] at holds
    unfold «agrees_with_all?/2» at holds
    dsimp only at holds
    split at holds
    · rename_i m_keys
      split at holds
      · rename_i o_keys
        obtain ⟨E, rfl, -, m_found⟩ := Term.getMapKeys_eq_cons m_keys
        obtain ⟨F, rfl, -, o_found⟩ := Term.getMapKeys_eq_cons o_keys
        obtain ⟨either, others⟩ := andAlso_true holds
        intro o' member a l c a' l' c' m_info o_info
        rcases List.mem_cons.mp member with rfl | member
        · obtain ⟨m_lnv, -, m_commit, -⟩ := m_info
          obtain ⟨o_lnv, o_log, -⟩ := o_info
          simp at m_found o_found
          rw [bound_iff, m_found.2.2] at m_lnv
          rw [bound_iff, m_found.2.1] at m_commit
          rw [bound_iff, o_found.2.1] at o_lnv
          rw [bound_iff, o_found.2.2] at o_log
          simp only [Option.some.injEq] at m_lnv m_commit o_lnv o_log
          subst m_lnv m_commit o_lnv o_log
          rcases (Except.orElse_eq_true _ _ _).mp either with le | ⟨-, le⟩
          · exact .inl (le_of_true le)
          · simp only [Erlang.erlang.«length/1_list», Except.ok_bind] at le
            exact .inr (le_of_true le)
        · exact agrees_true _ rest others o' member a l c a' l' c' m_info o_info
      · simp at holds
    · simp at holds

open Elixir.Vsr.Laws.ReplicaProperties in
theorem own_current_dvc {y : Term} {C : Int} (dvc : Dvc y) (holds : «own_current?/2» y (.integer C) = .ok Term.true) :
    Bound "commit_number" y (.integer C) := by
  obtain ⟨a, l, c, -, -, commit, -⟩ := dvc
  obtain ⟨E, rfl, found⟩ := keys_of_bound commit
  unfold «own_current?/2» at holds
  dsimp only at holds
  split at holds
  · rename_i keys
    obtain ⟨E', same, -, found'⟩ := Term.getMapKeys_eq_cons keys
    simp only [Term.map.injEq] at same
    subst same
    simp at found'
    rw [found'.2] at found
    simp only [Option.some.injEq] at found
    subst found
    rw [eq_of_true holds] at commit
    exact commit
  · simp at holds

theorem map_get_map (D : List (Term × Term)) (k : Term) :
    Elixir.Map.«get/2» (.map D) k = .ok ((Term.mapLookup D k).getD (.atom "nil")) := by
  unfold Elixir.Map.«get/2» Elixir.Map.«get/3»
  dsimp only
  rw [Term.getMapKeys_single]
  cases Term.mapLookup D k <;> rfl

open Elixir.Vsr.Laws.ReplicaProperties in
theorem decode_dvc {r e : Term} {L : List Term} {O C : Int} {N : Term} {D0 : List (Term × Term)}
    (base : Base r L O (.integer C)) (node : Bound "node_id" r N) (dvcs0 : Bound "do_view_changes" r (.map D0))
    (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.DoViewChange"))
    (agree : «do_view_changes_agree?/2» r e = .ok Term.true)
    (own : «own_do_view_change?/2» r e = .ok Term.true) :
    ∃ S, Agreeing S ∧ HeldIn S N C D0 ∧ S e ∧
      ∀ F, Bound "from" e F → Erlang.erlang.«==/2» F N = .ok Term.true → Bound "commit_number" e (.integer C) := by
  obtain ⟨E, rfl⟩ := base.map
  have r_struct := bound_iff.mp base.struct
  have r_commit := bound_iff.mp base.commit
  have r_node := bound_iff.mp node
  have r_dvcs := bound_iff.mp dvcs0
  have held_list : «held_do_view_changes/2» (Term.list (values D0)) e = .ok (Term.list (e :: values D0)) := by
    unfold «held_do_view_changes/2» Bound at *
    simp [struct, Term.list]
  unfold «do_view_changes_agree?/2» at agree
  simp only [Term.getMapKeys_map, List.mapM_cons, List.mapM_nil, r_struct, r_dvcs, Option.bind_eq_bind,
    Option.pure_def, Option.bind_some, Option.getD_some] at agree
  simp only [Erlang.maps.«values/1», Except.ok_bind, held_list] at agree
  obtain ⟨all_dvc, pairs⟩ := andAlso_true agree
  have dvcs := all_dvc_true _ all_dvc
  have agreeing : Agreeing (· ∈ e :: values D0) :=
    ⟨dvcs, fun m o a l c a' l' c' m_in o_in m_info o_info =>
      agrees_true m _ (pairs_true _ _ pairs m m_in) o o_in a l c a' l' c' m_info o_info⟩
  unfold «own_do_view_change?/2» at own
  simp only [Term.getMapKeys_map, List.mapM_cons, List.mapM_nil, r_struct, r_commit, r_dvcs, r_node,
    Option.bind_eq_bind, Option.pure_def, Option.bind_some, Option.getD_some] at own
  simp only [map_get_map, Except.ok_bind] at own
  obtain ⟨held_own, arriving_own⟩ := andAlso_true own
  refine ⟨_, agreeing, ⟨fun m member => List.mem_cons_of_mem _ member, fun y found => ?_⟩,
    List.mem_cons_self .., fun F from_bound same => ?_⟩
  · rw [found] at held_own
    exact own_current_dvc (dvcs y (List.mem_cons_of_mem _ (lookup_mem_values found))) held_own
  · have arrives : «arriving_own/2» N e = .ok e := by
      obtain ⟨Ev, rfl, -⟩ := keys_of_bound struct
      have e_struct := bound_iff.mp struct
      have e_from := bound_iff.mp from_bound
      unfold «arriving_own/2»
      simp [Term.getMapKeys_map, e_struct, e_from, same]
    rw [arrives, Except.ok_bind] at arriving_own
    exact own_current_dvc (dvcs e (List.mem_cons_self ..)) arriving_own

open Elixir.Vsr.Laws.ReplicaProperties in
theorem decode_covers {r e : Term} {L : List Term} {O C : Int} {SL : List Term}
    (base : Base r L O (.integer C)) (struct : Bound "__struct__" e (.atom "Elixir.Vsr.Message.StartView"))
    (logged : Bound "log" e (Term.list SL)) (covers : «start_view_covers?/2» r e = .ok Term.true) :
    C ≤ (SL.length : Int) := by
  obtain ⟨E, rfl⟩ := base.map
  obtain ⟨Ev, rfl, -⟩ := keys_of_bound struct
  have r_struct := bound_iff.mp base.struct
  have r_commit := bound_iff.mp base.commit
  have e_struct := bound_iff.mp struct
  have e_log := bound_iff.mp logged
  unfold «start_view_covers?/2» at covers
  simp only [Term.getMapKeys_map, List.mapM_cons, List.mapM_nil, r_struct, r_commit, e_struct, e_log,
    Option.bind_eq_bind, Option.pure_def, Option.bind_some, Option.getD_some] at covers
  simp only [Erlang.erlang.«length/1_list», Except.ok_bind] at covers
  exact le_of_true covers

end Elixir.Vsr.Laws.ReplicaCountersTest
