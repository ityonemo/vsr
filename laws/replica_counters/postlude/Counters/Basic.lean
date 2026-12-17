module

public import Elixir.Vsr.Laws.ReplicaCountersTest
public import Erlang.program

@[expose] public section

/-! The vocabulary of the counters proofs: computations that return or raise
an Erlang exception (`Returns`), and the facts every handler of
`Vsr.Replica` keeps of a replica (`Base`, `Good`). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest

/-! ### Computations that return -/

/-- A computation that returns a value `P` holds of, or raises an Erlang
exception: anything but `exhausted`, which no handler catches, and which a
translation cut-off or an exhausted dispatcher raises. -/
@[irreducible] def Returns (P : Term → Prop) (c : Except Exception Term) : Prop :=
  match c with
  | .ok v => P v
  | .error e => e ≠ .exhausted

@[simp] theorem Returns_ok {P : Term → Prop} {v : Term} : Returns P (.ok v) ↔ P v := by
  unfold Returns; rfl

@[simp] theorem Returns_pure {P : Term → Prop} {v : Term} : Returns P (pure v) ↔ P v := by
  unfold Returns; rfl

@[simp] theorem Returns_error {P : Term → Prop} {e : Exception} :
    Returns P (.error e) ↔ e ≠ .exhausted := by
  unfold Returns; rfl

theorem Returns.bind {P Q : Term → Prop} {c : Except Exception Term} {k : Term → Except Exception Term}
    (first : Returns Q c) (next : ∀ v, Q v → Returns P (k v)) : Returns P (c >>= k) := by
  cases c with
  | ok v => simp only [Returns_ok] at first; exact next v first
  | error e => simp only [Returns_error] at first; simpa using first

theorem Returns.mono {P Q : Term → Prop} {c : Except Exception Term}
    (holds : Returns P c) (weaker : ∀ v, P v → Q v) : Returns Q c := by
  cases c with
  | ok v => simp only [Returns_ok] at holds ⊢; exact weaker v holds
  | error e => simpa using holds

/-- A computation that returns, whatever it returns, or raises an Erlang exception. -/
abbrev Total (c : Except Exception Term) : Prop := Returns (fun _ => True) c

theorem Returns.of_eq {P : Term → Prop} {c : Except Exception Term} {v : Term}
    (returned : c = .ok v) (holds : P v) : Returns P c := by
  subst returned; simpa using holds

/-- The value a field access falls back to computing raises `badkey` or `badmap`. -/
@[simp] theorem no_parens_remote_ok (v k : Term) :
    ∃ e, Erlang.elixir_erl_pass.«no_parens_remote/2» v k = .ok e ∧
      ∀ x, e ≠ .tuple #[.atom "ok", x] := by
  unfold Erlang.elixir_erl_pass.«no_parens_remote/2»
  split <;> simp

/-! ### Replicas -/

/-- The map `v` binds the atom `k` to `x`. -/
abbrev Bound (k : String) (v x : Term) : Prop := Term.getMapKeys [.atom k] v = [x]

/-- The keys whose bindings `Base` follows. -/
def tracked : List String :=
  ["__struct__", "log", "op_number", "commit_number", "effects", "module", "cluster_size",
    "start_view_changes", "client_table", "replicas", "do_view_changes"]

/-- What a replica term holds: a `Vsr.Replica` running `Vsr.LawKv`, with the
log `L`, the op-number `O` and the commit-number `C`, and its other fields of
the types the handlers take them to be. -/
structure Base (v : Term) (L : List Term) (O : Int) (C : Term) : Prop where
  struct : Bound "__struct__" v (.atom "Elixir.Vsr.Replica")
  log : Bound "log" v (Term.list L)
  op : Bound "op_number" v (.integer O)
  commit : Bound "commit_number" v C
  effects : ∃ E, Bound "effects" v (Term.list E)
  module : Bound "module" v (.atom "Elixir.Vsr.LawKv")
  cluster : ∃ n : Int, Bound "cluster_size" v (.integer n) ∧ 1 ≤ n
  votes : ∃ S, Bound "start_view_changes" v (Term.list S)
  table : ∃ T, Bound "client_table" v (.map T)
  replicas : ∃ R M, Bound "replicas" v R ∧
    Term.getMapKeys [.atom "__struct__", .atom "map"] R = [.atom "Elixir.MapSet", .map M]
  dvcs : ∃ D, Bound "do_view_changes" v (.map D)

/-- Consistent counters: the op-number is the log's length, and the
commit-number is between zero and it. -/
def Good (L : List Term) (O C : Int) : Prop := L.length = O ∧ 0 ≤ C ∧ C ≤ O

/-- A replica with consistent counters. -/
def Rep (v : Term) : Prop := ∃ L O C, Base v L O (.integer C) ∧ Good L O C

theorem Base.map {v : Term} {L : List Term} {O : Int} {C : Term} (holds : Base v L O C) :
    ∃ entries, v = .map entries := by
  obtain ⟨entries, rfl, -⟩ := Term.getMapKeys_eq_cons holds.struct
  exact ⟨entries, rfl⟩

theorem Rep.map {v : Term} (holds : Rep v) : ∃ entries, v = .map entries := by
  obtain ⟨_, _, _, base, -⟩ := holds
  exact base.map

/-- Binding a key keeps the binding of every other key. -/
theorem Bound.put {k s : String} {x y : Term} {entries : List (Term × Term)}
    (holds : Bound k (.map entries) x) (other : s ≠ k) :
    Bound k (.map (Term.mapPut (.atom s) y entries)) x := by
  unfold Bound at *
  rw [Term.getMapKeys_mapPut]
  simp [holds, Ne.symm other]

theorem Bound.put_same {k : String} {y : Term} {entries : List (Term × Term)} :
    Bound k (.map (Term.mapPut (.atom k) y entries)) y := by
  unfold Bound
  rw [Term.getMapKeys_mapPut]
  simp

/-- Binding a key `Base` does not follow keeps it. -/
theorem Base.put {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} {s : String} {y : Term}
    (holds : Base (.map entries) L O C) (other : s ∉ tracked := by decide) :
    Base (.map (Term.mapPut (.atom s) y entries)) L O C := by
  simp only [tracked, List.mem_cons, List.not_mem_nil, or_false, not_or] at other
  obtain ⟨s1, s2, s3, s4, s5, s6, s7, s8, s9, s10, s11⟩ := other
  obtain ⟨struct, log, op, commit, ⟨E, effects⟩, module, ⟨n, cluster, one⟩, ⟨S, votes⟩, ⟨T, table⟩,
    ⟨R, M, replicas, set⟩, ⟨D, dvcs⟩⟩ := holds
  exact ⟨struct.put s1, log.put s2, op.put s3, commit.put s4, ⟨E, effects.put s5⟩, module.put s6,
    ⟨n, cluster.put s7, one⟩, ⟨S, votes.put s8⟩, ⟨T, table.put s9⟩, ⟨R, M, replicas.put s10, set⟩,
    ⟨D, dvcs.put s11⟩⟩

theorem Base.put_effects {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (E : List Term)
    (holds : Base (.map entries) L O C) :
    Base (.map (Term.mapPut (.atom "effects") (Term.list E) entries)) L O C := by
  obtain ⟨struct, log, op, commit, -, module, ⟨n, cluster, one⟩, ⟨S, votes⟩, ⟨T, table⟩,
    ⟨R, M, replicas, set⟩, ⟨D, dvcs⟩⟩ := holds
  exact ⟨struct.put (by decide), log.put (by decide), op.put (by decide), commit.put (by decide),
    ⟨E, Bound.put_same⟩, module.put (by decide), ⟨n, cluster.put (by decide), one⟩,
    ⟨S, votes.put (by decide)⟩, ⟨T, table.put (by decide)⟩, ⟨R, M, replicas.put (by decide), set⟩,
    ⟨D, dvcs.put (by decide)⟩⟩

theorem Base.put_log {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (L' : List Term)
    (holds : Base (.map entries) L O C) :
    Base (.map (Term.mapPut (.atom "log") (Term.list L') entries)) L' O C := by
  obtain ⟨struct, -, op, commit, ⟨E, effects⟩, module, ⟨n, cluster, one⟩, ⟨S, votes⟩, ⟨T, table⟩,
    ⟨R, M, replicas, set⟩, ⟨D, dvcs⟩⟩ := holds
  exact ⟨struct.put (by decide), Bound.put_same, op.put (by decide), commit.put (by decide),
    ⟨E, effects.put (by decide)⟩, module.put (by decide), ⟨n, cluster.put (by decide), one⟩,
    ⟨S, votes.put (by decide)⟩, ⟨T, table.put (by decide)⟩, ⟨R, M, replicas.put (by decide), set⟩,
    ⟨D, dvcs.put (by decide)⟩⟩

theorem Base.put_op {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (O' : Int)
    (holds : Base (.map entries) L O C) :
    Base (.map (Term.mapPut (.atom "op_number") (.integer O') entries)) L O' C := by
  obtain ⟨struct, log, -, commit, ⟨E, effects⟩, module, ⟨n, cluster, one⟩, ⟨S, votes⟩, ⟨T, table⟩,
    ⟨R, M, replicas, set⟩, ⟨D, dvcs⟩⟩ := holds
  exact ⟨struct.put (by decide), log.put (by decide), Bound.put_same, commit.put (by decide),
    ⟨E, effects.put (by decide)⟩, module.put (by decide), ⟨n, cluster.put (by decide), one⟩,
    ⟨S, votes.put (by decide)⟩, ⟨T, table.put (by decide)⟩, ⟨R, M, replicas.put (by decide), set⟩,
    ⟨D, dvcs.put (by decide)⟩⟩

theorem Base.put_commit {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (C' : Term)
    (holds : Base (.map entries) L O C) :
    Base (.map (Term.mapPut (.atom "commit_number") C' entries)) L O C' := by
  obtain ⟨struct, log, op, -, ⟨E, effects⟩, module, ⟨n, cluster, one⟩, ⟨S, votes⟩, ⟨T, table⟩,
    ⟨R, M, replicas, set⟩, ⟨D, dvcs⟩⟩ := holds
  exact ⟨struct.put (by decide), log.put (by decide), op.put (by decide), Bound.put_same,
    ⟨E, effects.put (by decide)⟩, module.put (by decide), ⟨n, cluster.put (by decide), one⟩,
    ⟨S, votes.put (by decide)⟩, ⟨T, table.put (by decide)⟩, ⟨R, M, replicas.put (by decide), set⟩,
    ⟨D, dvcs.put (by decide)⟩⟩

theorem Base.put_votes {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (S : List Term)
    (holds : Base (.map entries) L O C) :
    Base (.map (Term.mapPut (.atom "start_view_changes") (Term.list S) entries)) L O C := by
  obtain ⟨struct, log, op, commit, ⟨E, effects⟩, module, ⟨n, cluster, one⟩, -, ⟨T, table⟩,
    ⟨R, M, replicas, set⟩, ⟨D, dvcs⟩⟩ := holds
  exact ⟨struct.put (by decide), log.put (by decide), op.put (by decide), commit.put (by decide),
    ⟨E, effects.put (by decide)⟩, module.put (by decide), ⟨n, cluster.put (by decide), one⟩,
    ⟨S, Bound.put_same⟩, ⟨T, table.put (by decide)⟩, ⟨R, M, replicas.put (by decide), set⟩,
    ⟨D, dvcs.put (by decide)⟩⟩

theorem Base.put_table {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (T : List (Term × Term))
    (holds : Base (.map entries) L O C) :
    Base (.map (Term.mapPut (.atom "client_table") (.map T) entries)) L O C := by
  obtain ⟨struct, log, op, commit, ⟨E, effects⟩, module, ⟨n, cluster, one⟩, ⟨S, votes⟩, -,
    ⟨R, M, replicas, set⟩, ⟨D, dvcs⟩⟩ := holds
  exact ⟨struct.put (by decide), log.put (by decide), op.put (by decide), commit.put (by decide),
    ⟨E, effects.put (by decide)⟩, module.put (by decide), ⟨n, cluster.put (by decide), one⟩,
    ⟨S, votes.put (by decide)⟩, ⟨T, Bound.put_same⟩, ⟨R, M, replicas.put (by decide), set⟩,
    ⟨D, dvcs.put (by decide)⟩⟩

theorem Base.put_dvcs {entries : List (Term × Term)} {L : List Term} {O : Int} {C : Term} (D : List (Term × Term))
    (holds : Base (.map entries) L O C) :
    Base (.map (Term.mapPut (.atom "do_view_changes") (.map D) entries)) L O C := by
  obtain ⟨struct, log, op, commit, ⟨E, effects⟩, module, ⟨n, cluster, one⟩, ⟨S, votes⟩, ⟨T, table⟩,
    ⟨R, M, replicas, set⟩, -⟩ := holds
  exact ⟨struct.put (by decide), log.put (by decide), op.put (by decide), commit.put (by decide),
    ⟨E, effects.put (by decide)⟩, module.put (by decide), ⟨n, cluster.put (by decide), one⟩,
    ⟨S, votes.put (by decide)⟩, ⟨T, table.put (by decide)⟩, ⟨R, M, replicas.put (by decide), set⟩,
    ⟨D, Bound.put_same⟩⟩

/-- `maps:update/3` of a key a map binds. -/
theorem update_bound {k : String} {x y : Term} {entries : List (Term × Term)}
    (holds : Bound k (.map entries) x) :
    Erlang.maps.«update/3» (.atom k) y (.map entries) = .ok (.map (Term.mapPut (.atom k) y entries)) :=
  Erlang.maps.update_of_getMapKeys holds

/-- `maps:update/3` of any key of a map binds it, or raises `badkey`. -/
theorem update_cases (k y : Term) (entries : List (Term × Term)) :
    Erlang.maps.«update/3» k y (.map entries) = .ok (.map (Term.mapPut k y entries)) ∨
      ∃ e, Erlang.maps.«update/3» k y (.map entries) = .error e ∧ e ≠ .exhausted := by
  simp only [Erlang.maps.«update/3»]
  split
  · exact .inl rfl
  · exact .inr ⟨_, rfl, by simp⟩

/-! ### Builtins that return or raise -/

theorem total_of_ne {c : Except Exception Term} (ne : ∀ e, c = .error e → e ≠ .exhausted) : Total c := by
  cases c with
  | ok => simp
  | error e => simpa using ne e rfl

theorem length_total (x : Term) : Total (Erlang.erlang.«length/1» x) := by
  induction x with
  | cons head tail _ ih =>
    unfold Erlang.erlang.«length/1»
    cases h : Erlang.erlang.«length/1» tail with
    | error e => rw [h] at ih; simpa using ih
    | ok n => cases n <;> simp
  | _ => unfold Erlang.erlang.«length/1»; simp

theorem float_elim_error {o : Option Term.FiniteFloat} {e : Exception}
    (h : (o.elim (throw (Exception.error (Term.atom "badarith"))) fun value => Except.ok (Term.float value)) =
      (Except.error e : Except Exception Term)) : e ≠ .exhausted := by
  cases o <;> simp at h
  subst h; simp

theorem minus_total (x y : Term) : Total (Erlang.erlang.«-/2» x y) :=
  total_of_ne fun e h => by
    unfold Erlang.erlang.«-/2» at h
    split at h
    all_goals first
      | (injection h with h; subst h; simp)
      | (cases h)
      | exact float_elim_error h

theorem plus_total (x y : Term) : Total (Erlang.erlang.«+/2» x y) :=
  total_of_ne fun e h => by
    unfold Erlang.erlang.«+/2» at h
    split at h
    all_goals first
      | (injection h with h; subst h; simp)
      | (cases h)
      | exact float_elim_error h

theorem div_total (x y : Term) : Total (Erlang.erlang.«div/2» x y) :=
  total_of_ne fun e h => by
    unfold Erlang.erlang.«div/2» at h
    split at h <;> (try split at h) <;> simp_all <;> (subst h; simp)

theorem not_total (x : Term) : Total (Erlang.erlang.«not/1» x) :=
  total_of_ne fun e h => by
    unfold Erlang.erlang.«not/1» at h
    split at h <;> simp_all <;> (subst h; simp)

theorem andAlso_total {a b : Except Exception Term} (bad : Bool) (left : Total a) (right : Total b) :
    Total (Except.andAlso a b bad) := by
  rw [Except.andAlso_eq]
  refine Returns.bind left fun x _ => ?_
  split
  · exact right
  · simp
  · simp

theorem orElse_total {a b : Except Exception Term} (bad : Bool) (left : Total a) (right : Total b) :
    Total (Except.orElse a b bad) := by
  rw [Except.orElse_eq]
  refine Returns.bind left fun x _ => ?_
  split
  · simp
  · exact right
  · simp

theorem guard_returns {P : Term → Prop} {c : Except Exception Term}
    {body next : Unit → Except Exception Term} (checked : Total c)
    (passed : Returns P (body ())) (failed : Returns P (next ())) : Returns P (Except.guard c body next) := by
  cases c with
  | ok v =>
    simp only [Except.guard_ok]
    split
    · exact passed
    · exact failed
  | error e =>
    simp only [Returns_error] at checked
    simp only [Except.guard_eq, Except.tryWith_error _ _ _ checked]
    exact failed

theorem tryWith_total {c : Except Exception Term} {next : Term → Except Exception Term}
    {handler : Exception → Except Exception Term} (checked : Total c) (each : ∀ v, Total (next v))
    (handled : ∀ e, e ≠ .exhausted → Total (handler e)) : Total (Except.tryWith c next handler) := by
  cases c with
  | ok v => simpa using each v
  | error e =>
    simp only [Returns_error] at checked
    rw [Except.tryWith_error _ _ _ checked]
    exact handled e checked

theorem map_get_total (k v : Term) : Total (Erlang.erlang.«map_get/2» k v) :=
  total_of_ne fun e h => by
    unfold Erlang.erlang.«map_get/2» at h
    split at h <;> (try split at h) <;> simp_all <;> (subst h; simp)

theorem andAlso_returns {a b : Except Exception Term} (bad : Bool) (left : Total a) (right : Total b) :
    Returns (fun r => r = Term.true → a = .ok Term.true ∧ b = .ok Term.true) (Except.andAlso a b bad) := by
  rw [Except.andAlso_eq]
  cases a with
  | error e => simpa using left
  | ok x =>
    simp only [Except.ok_bind]
    split
    · cases b with
      | error e => simpa using right
      | ok y => simp only [Returns_ok]; intro same; subst same; simp
    · simp
    · simp

end Elixir.Vsr.Laws.ReplicaCountersTest
