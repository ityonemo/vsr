module

public import Elixir.Vsr.Laws.ReplicaCountersTest
public import Erlang.program

@[expose] public section

/-! Lemmas about the translated `Vsr.Replica`, for the laws of
`laws/replica_counters_test.exs`.

`Returns P c` says that a computation returns a value `P` holds of, or raises
an Erlang exception: anything but `exhausted`, which no handler catches, and
which a translation cut-off or an exhausted dispatcher raises. The laws catch
the exceptions a step raises (a crash), so what they need of a step is
`Returns Stepped`. -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Grn

/-- A computation that returns a value `P` holds of, or raises an Erlang
exception (anything but `exhausted`, which no handler catches). -/
@[irreducible] def Returns (P : Term → Prop) (c : Except Exception Term) : Prop :=
  match c with
  | .ok v => P v
  | .error e => e ≠ .exhausted

@[simp] theorem Returns_ok {P : Term → Prop} {v : Term} : Returns P (.ok v) ↔ P v := by
  unfold Returns; rfl

@[simp] theorem Returns_error {P : Term → Prop} {e : Exception} :
    Returns P (.error e) ↔ e ≠ .exhausted := by
  unfold Returns; rfl

theorem Returns.bind {P Q : Term → Prop} {c : Except Exception Term} {k : Term → Except Exception Term}
    (first : Returns Q c) (next : ∀ v, Q v → Returns P (k v)) : Returns P (c >>= k) := by
  cases c with
  | ok v => simp only [Returns_ok] at first; exact next v first
  | error e => simp only [Returns_error] at first; simpa using first

/-- What the counters law needs of a step: it returns `{stepped, effects}`
with consistent counters. -/
def Stepped (v : Term) : Prop :=
  ∃ stepped effects, v = .tuple #[stepped, effects] ∧
    Elixir.Vsr.Laws.ReplicaProperties.«counters_consistent?/1» stepped = .ok (.atom "true")

theorem keeps_of_returns (d : Dispatcher) (replica event : Term)
    (returns : Returns Stepped (Elixir.Vsr.Replica.«step/2» d replica event)) :
    Elixir.Vsr.Laws.ReplicaProperties.«step_keeps_counters?/2» d replica event = .ok (.atom "true") := by
  unfold Elixir.Vsr.Laws.ReplicaProperties.«step_keeps_counters?/2»
    Elixir.Vsr.Laws.ReplicaProperties.«safe_step/2»
  cases h : Elixir.Vsr.Replica.«step/2» d replica event with
  | ok v =>
    rw [h, Returns_ok] at returns
    obtain ⟨stepped, effects, rfl, consistent⟩ := returns
    simpa using consistent
  | error e =>
    rw [h, Returns_error] at returns
    cases e with
    | exhausted => exact absurd rfl returns
    | _ => rfl


@[simp] theorem bind_error_ne_ok {α β : Type} (c : Except Exception α) (e : Exception) (v : β) :
    ((c >>= fun _ => (Except.error e : Except Exception β)) = .ok v) ↔ False := by
  cases c <;> simp [bind, Except.bind]

@[simp] theorem andAlso_error_ne_true (left : Except Exception Term) (e : Exception) (badbool : Bool) :
    (Except.andAlso left (.error e) badbool = .ok (.atom "true")) ↔ False := by
  unfold Except.andAlso
  cases left with
  | error => simp [bind, Except.bind]
  | ok value => simp only [Except.ok_bind]; split <;> simp

/-- The counters of a log `L`, op-number `O` and commit-number `C` are
consistent, as `counters_consistent?/1` computes it. -/
def Consistent (L O C : Term) : Prop :=
  (do
    let n ← Erlang.erlang.«length/1» L
    Except.andAlso (Erlang.erlang.«==/2» n O) (Erlang.erlang.«=</2» C O)) = .ok (.atom "true")

/-- A replica's counters: the struct tag and the three keys, bound to
consistent values. -/
def Counters (v : Term) : Prop :=
  ∃ L O C, Term.getMapKeys [.atom "__struct__"] v = [.atom "Elixir.Vsr.Replica"] ∧
    Term.getMapKeys [.atom "log"] v = [L] ∧ Term.getMapKeys [.atom "op_number"] v = [O] ∧
    Term.getMapKeys [.atom "commit_number"] v = [C] ∧ Consistent L O C

open Elixir.Vsr.Laws.ReplicaProperties in
theorem counters_of_Counters {v : Term} (holds : Counters v) :
    «counters_consistent?/1» v = .ok (.atom "true") := by
  obtain ⟨L, O, C, struct, log, op, commit, consistent⟩ := holds
  unfold «counters_consistent?/1»
  simp only [struct, log, op, commit, Except.pure_eq_ok, Except.ok_bind]
  exact consistent

open Elixir.Vsr.Laws.ReplicaProperties in
theorem Counters_of_counters {v : Term} (holds : «counters_consistent?/1» v = .ok (.atom "true")) :
    Counters v := by
  unfold «counters_consistent?/1» at holds
  simp only at holds
  split at holds
  · rename_i struct
    revert holds
    cases log : Term.getMapKeys [.atom "log"] v with
    | nil => simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]; split <;> simp
    | cons L rest =>
      cases rest with
      | cons _ _ => simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]; split <;> simp
      | nil =>
      cases op : Term.getMapKeys [.atom "op_number"] v with
      | nil => simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]; split <;> simp
      | cons O rest =>
        cases rest with
        | cons _ _ => simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]; split <;> simp
        | nil =>
        cases commit : Term.getMapKeys [.atom "commit_number"] v with
        | nil => simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]; split <;> (intro holds; obtain ⟨n, -, holds⟩ := (Except.bind_eq_ok _ _ _).1 holds; simp at holds)
        | cons C rest =>
          cases rest with
          | cons _ _ => simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]; split <;> (intro holds; obtain ⟨n, -, holds⟩ := (Except.bind_eq_ok _ _ _).1 holds; simp at holds)
          | nil =>
            intro holds
            simp only [Except.pure_eq_ok, Except.ok_bind] at holds
            exact ⟨L, O, C, struct, log, op, commit, holds⟩
  · simp at holds

/-- What every step keeps of a replica: its counters, and its effects as a
proper list. -/
def Inv (v : Term) : Prop :=
  Counters v ∧ ∃ l, Term.getMapKeys [.atom "effects"] v = [Term.list l]

/-- Binding a key other than the counters' keeps them. -/
theorem Counters_mapPut {entries : List (Term × Term)} {key value : Term}
    (holds : Counters (.map entries))
    (s : Term.compareExact (Term.fuel (.atom "__struct__") key) (.atom "__struct__") key ≠ .eq)
    (l : Term.compareExact (Term.fuel (.atom "log") key) (.atom "log") key ≠ .eq)
    (o : Term.compareExact (Term.fuel (.atom "op_number") key) (.atom "op_number") key ≠ .eq)
    (c : Term.compareExact (Term.fuel (.atom "commit_number") key) (.atom "commit_number") key ≠ .eq) :
    Counters (.map (Term.mapPut key value entries)) := by
  obtain ⟨L, O, C, hs, hl, ho, hc, consistent⟩ := holds
  refine ⟨L, O, C, ?_, ?_, ?_, ?_, consistent⟩ <;> rw [Term.getMapKeys_mapPut] <;> simp [*]

theorem Inv_emit_effects {entries : List (Term × Term)} {l : List Term} (e : Term)
    (holds : Inv (.map entries)) :
    Inv (.map (Term.mapPut (.atom "effects") (.cons e (Term.list l)) entries)) := by
  refine ⟨Counters_mapPut holds.1 (by decide) (by decide) (by decide) (by decide), e :: l, ?_⟩
  rw [Term.getMapKeys_mapPut]
  simp [Term.list]

theorem Inv_map {v : Term} (holds : Inv v) : ∃ entries, v = .map entries := by
  obtain ⟨⟨_, _, _, hs, _⟩, _⟩ := holds
  obtain ⟨entries, rfl, _⟩ := Term.getMapKeys_eq_cons hs
  exact ⟨entries, rfl⟩

open Elixir.Vsr.Replica in
theorem emit_inv {v : Term} (e : Term) (holds : Inv v) :
    ∃ v', «emit/2» v e = .ok v' ∧ Inv v' := by
  obtain ⟨entries, rfl⟩ := Inv_map holds
  obtain ⟨l, effects⟩ := holds.2
  refine ⟨_, ?_, Inv_emit_effects (l := l) e holds⟩
  unfold «emit/2»
  simp only [effects, Except.pure_eq_ok, Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  exact Erlang.maps.update_of_getMapKeys effects

/-- A GET-REQUEST-NUMBER, as the law builds it. -/
def grn (client : Term) : Term :=
  .map [(.atom "__struct__", .atom "Elixir.Vsr.Message.GetRequestNumber"), (.atom "client_id", client)]

open Elixir.Vsr.Replica in
theorem get_request_number_inv {v : Term} (client : Term) (holds : Inv v) :
    Returns Inv («get_request_number_impl/2» (grn client) v) := by
  obtain ⟨entries, rfl⟩ := Inv_map holds
  unfold «get_request_number_impl/2»
  have event : Term.getMapKeys [.atom "__struct__", .atom "client_id"] (grn client) =
      [.atom "Elixir.Vsr.Message.GetRequestNumber", client] := by
    simp [grn, Term.getMapKeys_map, Term.mapLookup]
  simp only [event]
  split
  · simp only [Except.pure_eq_ok, Except.ok_bind]
    rename_i table _
    cases found : Erlang.maps.«find/2» client table with
    | error e =>
      simp only [Except.error_bind]
      revert found; unfold Erlang.maps.«find/2»; split <;> (try split) <;> simp <;> (intro h; subst h; simp)
    | ok r =>
      simp only [Except.ok_bind]
      refine Returns.bind (Q := fun _ => True) (by split <;> simp) fun number _ => ?_
      split
      · simp only [Except.ok_bind]
        obtain ⟨v', emitted, inv⟩ := emit_inv (Term.tuple #[Term.atom "reply", client,
          Term.map [(Term.atom "__struct__", Term.atom "Elixir.Vsr.Message.RequestNumber"),
            (Term.atom "replica", _), (Term.atom "request_number", number)]]) holds
        rw [emitted, Returns_ok]; exact inv
      · simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]
  · simp [Erlang.elixir_erl_pass.«no_parens_remote/2»]

open Elixir.Vsr.Replica in
theorem durable_returns (entries : List (Term × Term)) :
    Returns (fun _ => True) («durable_state/1» (.map entries)) := by
  unfold «durable_state/1»
  simp only []
  repeat' (split <;> try simp only [Except.pure_eq_ok, Except.ok_bind, Except.error_bind, Returns_ok, Returns_error,
    Erlang.elixir_erl_pass.«no_parens_remote/2»])
  all_goals simp

open Elixir.Vsr.Replica in
theorem route_grn {v : Term} (d : Dispatcher) (client : Term) :
    «route/2» d (grn client) v = «get_request_number_impl/2» (grn client) v := by
  unfold «route/2»
  have tag : Term.getMapKeys [.atom "__struct__"] (grn client) = [.atom "Elixir.Vsr.Message.GetRequestNumber"] := by
    simp [grn, Term.getMapKeys_map, Term.mapLookup]
  simp only [tag]

theorem Inv_set_effects {entries : List (Term × Term)} (l : List Term)
    (holds : Inv (.map entries)) :
    Inv (.map (Term.mapPut (.atom "effects") (Term.list l) entries)) := by
  refine ⟨Counters_mapPut holds.1 (by decide) (by decide) (by decide) (by decide), l, ?_⟩
  rw [Term.getMapKeys_mapPut]
  simp

theorem Inv_put_log_write {entries : List (Term × Term)} (y : Term) (holds : Inv (.map entries)) :
    Inv (.map (Term.mapPut (.atom "log_write") y entries)) := by
  obtain ⟨l, effects⟩ := holds.2
  refine ⟨Counters_mapPut holds.1 (by decide) (by decide) (by decide) (by decide), l, ?_⟩
  rw [Term.getMapKeys_mapPut]
  simpa using effects

theorem update_log_write_inv {entries : List (Term × Term)} (y : Term) (holds : Inv (.map entries)) :
    Returns Inv (Erlang.maps.«update/3» (.atom "log_write") y (.map entries)) := by
  simp only [Erlang.maps.«update/3»]
  split
  · rw [Returns_ok]; exact Inv_put_log_write y holds
  · simp

/-- Reading a field returns or raises. -/
macro "read_any" : tactic =>
  `(tactic| refine Returns.bind (Q := fun _ => True)
      (by repeat' (first | (simp_all [Erlang.elixir_erl_pass.«no_parens_remote/2»]; done) | split)) fun _ _ => ?_)

open Elixir.Vsr.Replica in
theorem emit_persist_inv {v : Term} (holds : Inv v) : Returns Inv («emit_persist/1» v) := by
  obtain ⟨entries, rfl⟩ := Inv_map holds
  unfold «emit_persist/1»
  dsimp only
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true]
  refine Returns.bind (update_log_write_inv _ holds) fun v' inv' => ?_
  refine Returns.bind (durable_returns entries) fun durable _ => ?_
  read_any
  obtain ⟨v'', emitted, inv⟩ := emit_inv _ inv'
  rw [emitted, Returns_ok]; exact inv

theorem reverse_returns (d : Dispatcher) (l : List Term) :
    Returns (fun _ => True) (Elixir.Enum.«reverse/1» d (Term.list l)) := by
  unfold Elixir.Enum.«reverse/1»
  match l with
  | [] => simp
  | [_] => simp
  | [_, _] => simp [Term.list]
  | a :: b :: c :: rest =>
    simp only
    rw [Erlang.lists.«reverse/2_lists»]
    simp

/-- The step's own entry: a replica whose effects are empty. -/
theorem Inv_of_step_entry {r : Term} (holds : Counters r)
    (matched : Term.getMapKeys [.atom "__struct__", .atom "effects", .atom "log_write"] r =
      [.atom "Elixir.Vsr.Replica", .nil, .atom "nil"]) :
    Inv r := by
  obtain ⟨entries, rfl, -, found⟩ := Term.getMapKeys_eq_cons matched
  refine ⟨holds, [], ?_⟩
  rw [Term.getMapKeys_single, found (.atom "effects", .nil) (by simp)]
  rfl

open Elixir.Vsr.Replica in
theorem step_grn (d : Dispatcher) {r : Term} (client : Term) (holds : Counters r) :
    Returns Stepped («step/2» d r (grn client)) := by
  unfold «step/2»
  simp only []
  split
  · rename_i matched
    have inv := Inv_of_step_entry holds matched
    obtain ⟨entries, rfl⟩ := Inv_map inv
    refine Returns.bind (durable_returns entries) fun durable _ => ?_
    rw [route_grn]
    refine Returns.bind (get_request_number_inv client inv) fun stepped inv => ?_
    obtain ⟨entries', rfl⟩ := Inv_map inv
    refine Returns.bind (durable_returns entries') fun durable' _ => ?_
    refine Returns.bind (Q := fun _ => True) ?_ fun _ _ => ?_
    · rw [Except.andAlso_eq]
      refine Returns.bind (Q := fun _ => True) (by simp [Erlang.erlang.«==/2»]) fun _ _ => ?_
      split
      · read_any
        simp [Erlang.erlang.«==/2»]
      · simp
      · simp
    refine Returns.bind (Q := Inv) ?_ fun persisted pinv => ?_
    · split
      all_goals first
        | exact emit_persist_inv inv
        | (simp only [Except.pure_eq_ok, Returns_ok]; exact inv)
        | simp
    · obtain ⟨entries'', rfl⟩ := Inv_map pinv
      obtain ⟨l, effects⟩ := pinv.2
      simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, Erlang.maps.update_of_getMapKeys effects,
        Except.ok_bind, Except.pure_eq_ok, effects]
      refine Returns.bind (reverse_returns d l) fun reversed _ => ?_
      simp only [Returns_ok]
      exact ⟨_, _, rfl, counters_of_Counters (Inv_set_effects [] pinv).1⟩
  · simp

theorem grn_law (replica client_id : Term)
    (requires : «get_request_number_keeps_counters:requires/2» replica client_id = Except.ok Term.true) :
    ∃ bound : Nat, ∀ depth : Nat, bound ≤ depth →
      Lynx.apply «get_request_number_keeps_counters:ensures/2» Erlang.program.fun_table depth replica client_id =
        Except.ok Term.true :=
  ⟨0, fun _ _ => keeps_of_returns _ _ _ (step_grn _ client_id (Counters_of_counters requires))⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Grn
