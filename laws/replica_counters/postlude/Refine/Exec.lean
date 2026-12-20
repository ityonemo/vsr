module

public import Refine.Quiet

@[expose] public section

/-! Executing committed operations (§5.4). The state machine runs the
operations of the newly committed log entries in order, the client table
records each result, and a primary sends each client its REPLY. Each result
is the answer to its request at its place in the committed commands
(`Answer`), and the state machine is the committed commands executed from
its start (`ExecOk`). -/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

open Elixir.Vsr.Laws.ReplicaCountersTest

variable {c : Vrr.Config}

theorem LogAbs.append : ∀ {m : Nat} {A a B b : List Term}, LogAbs m A a → LogAbs (m + A.length) B b →
    LogAbs m (A ++ B) (a ++ b)
  | _, [], [], _, _, _, h => by simpa using h
  | m, x :: A, y :: a, _, _, ⟨entry, rest⟩, h =>
    ⟨entry, LogAbs.append rest (by simpa [Nat.add_assoc, Nat.add_comm 1] using h)⟩
  | _, [], _ :: _, _, _, h, _ => h.elim
  | _, _ :: _, [], _, _, h, _ => h.elim

theorem LogAbs.take : ∀ {m : Nat} {A a : List Term} (j : Nat), LogAbs m A a → LogAbs m (A.take j) (a.take j)
  | _, [], [], _, _ => by simp [LogAbs]
  | _, _ :: _, _ :: _, 0, _ => by simp [LogAbs]
  | _, _ :: _, _ :: _, j + 1, ⟨entry, rest⟩ => ⟨entry, LogAbs.take j rest⟩
  | _, [], _ :: _, _, h => h.elim
  | _, _ :: _, [], _, h => h.elim

theorem compareExact_self' (a : Term) : Same a a := Term.compareExact_self a

theorem take_prefix {α : Type} (l : List α) {a b : Nat} (le : a ≤ b) : l.take a <+: l.take b :=
  ⟨(l.drop a).take (b - a), by rw [← List.take_add]; congr 1; omega⟩

theorem LogAbs.drop : ∀ {m : Nat} {A a : List Term} (j : Nat), LogAbs m A a →
    LogAbs (m + j) (A.drop j) (a.drop j)
  | _, [], [], _, _ => by simp [LogAbs]
  | _, _ :: _, _ :: _, 0, h => by simpa using h
  | m, _ :: _, _ :: _, j + 1, ⟨_, rest⟩ => by
    simp only [List.drop_succ_cons]
    rw [show m + (j + 1) = m + 1 + j by omega]
    exact LogAbs.drop j rest
  | _, [], _ :: _, _, h => h.elim
  | _, _ :: _, [], _, h => h.elim

/-- The entries of a log numbered from `m` have the numbers `m` on. -/
theorem LogAbs.numbered : ∀ {m : Nat} {A a : List Term}, LogAbs m A a → ∀ e ∈ A,
    ∃ k : Nat, Bound "op_number" e (.integer k) ∧ m ≤ k ∧ k < m + A.length
  | _, [], _, _, _, h => by simp at h
  | m, _ :: _, _ :: _, ⟨entry, rest⟩, e, h => by
    rcases List.mem_cons.mp h with rfl | h
    · obtain ⟨client, request, op, num, -⟩ := entry
      exact ⟨m, num, Nat.le_refl _, by simp⟩
    · obtain ⟨k, hk, lo, hi⟩ := LogAbs.numbered rest e h
      exact ⟨k, hk, by omega, by simp; omega⟩
  | _, _ :: _, [], h, _, _ => h.elim

/-- The log entry `e` is numbered from `lo` to `hi`. -/
def InRange (lo hi : Int) (e : Term) : Prop :=
  ∃ k : Int, Bound "op_number" e (.integer k) ∧ lo ≤ k ∧ k ≤ hi

open Classical in
theorem filter_list_prop (d : Dispatcher) (f : Term) (P : Term → Prop) :
    ∀ l : List Term, (∀ x ∈ l, d.pure f #[x] = .ok (boolTerm (decide (P x)))) →
      Elixir.Enum.«filter_list/2» d (Term.list l) f = .ok (Term.list (l.filter fun x => decide (P x)))
  | [], _ => by unfold Elixir.Enum.«filter_list/2»; simp
  | x :: rest, each => by
    unfold Elixir.Enum.«filter_list/2»
    rw [each x List.mem_cons_self]
    have tail := filter_list_prop d f P rest fun y hy => each y (List.mem_cons_of_mem _ hy)
    by_cases hx : P x
    · simp [hx, boolTerm, tail, Except.guard_ok]
    · simp [hx, boolTerm, tail, Except.guard_ok]

open Elixir.Vsr.Replica in
theorem range_fun (depth : Nat) {lo hi k : Int} {e : Term} (num : Bound "op_number" e (.integer k)) :
    (disp depth).pure (.function false "Elixir.Vsr.Replica" "-log_entries_range/3-fun-0-" 1
      #[.integer lo, .integer hi]) #[e] = .ok (boolTerm (decide (lo ≤ k ∧ k ≤ hi))) := by
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-log_entries_range/3-fun-0-/1».pure]
  unfold «-log_entries_range/3-fun-0-/3»
  simp only [show Term.getMapKeys [.atom "op_number"] e = [.integer k] from num, Except.pure_eq_ok,
    Except.ok_bind, Erlang.erlang.«>=/2_integers», Erlang.erlang.«=</2_integers»]
  by_cases hl : k ≥ lo <;> by_cases hh : k ≤ hi <;> simp [hl, hh, boolTerm, Term.true, Term.false] <;> omega

theorem not_inRange {lo hi : Int} {e : Term} {k : Nat} (num : Bound "op_number" e (.integer k))
    (out : (k : Int) < lo ∨ hi < k) : ¬ InRange lo hi e := by
  rintro ⟨k', hk', lo', hi'⟩
  have := bound_unique num hk'
  simp only [Term.integer.injEq] at this
  omega

open Classical in
/-- Of a log numbered from 1, the entries numbered `C + 1` to `n` are the
slice after the first `C`. -/
theorem filter_slice {L cmds : List Term} (logAbs : LogAbs 1 L cmds) {C n : Nat} (le : C ≤ n) :
    L.filter (fun e => decide (InRange (C + 1) n e)) = (L.drop C).take (n - C) := by
  have hA : (L.take C).filter (fun e => decide (InRange (C + 1) n e)) = [] := by
    refine List.filter_eq_nil_iff.mpr fun e he => ?_
    obtain ⟨k, num, -, hi⟩ := (logAbs.take C).numbered e he
    have : (L.take C).length ≤ C := by simp; omega
    simpa using not_inRange num (.inl (by omega))
  have hB : ((L.drop C).take (n - C)).filter (fun e => decide (InRange (C + 1) n e)) =
      (L.drop C).take (n - C) := by
    refine List.filter_eq_self.mpr fun e he => ?_
    obtain ⟨k, num, lo, hi⟩ := ((logAbs.drop C).take (n - C)).numbered e he
    have : ((L.drop C).take (n - C)).length ≤ n - C := by simp; omega
    exact decide_eq_true ⟨k, num, by omega, by omega⟩
  have hD : ((L.drop C).drop (n - C)).filter (fun e => decide (InRange (C + 1) n e)) = [] := by
    refine List.filter_eq_nil_iff.mpr fun e he => ?_
    obtain ⟨k, num, lo, -⟩ := ((logAbs.drop C).drop (n - C)).numbered e he
    simpa using not_inRange num (.inr (by omega))
  have key : (L.take C ++ ((L.drop C).take (n - C) ++ (L.drop C).drop (n - C))).filter
      (fun e => decide (InRange (C + 1) n e)) = (L.drop C).take (n - C) := by
    rw [List.filter_append, List.filter_append, hA, hB, hD]; simp
  rwa [List.take_append_drop, List.take_append_drop] at key

/-- The state machine, from `I`, executes the operations of the log entries
`es` in turn, pairing each entry with its result in `ys`, and ends in `I'`. -/
inductive Ran : Term → List Term → List Term → Term → Prop
  | nil (I : Term) : Ran I [] [] I
  | cons {I I' I'' e op x : Term} {es ys : List Term} :
      Bound "operation" e op → Elixir.Vsr.LawKv.«handle_commit/2» op I = .ok (.tuple #[I', x]) →
      Ran I' es ys I'' → Ran I (e :: es) (.tuple #[e, x] :: ys) I''

/-- An operation `Vsr.LawKv` executes: a read, a write or a compare-and-swap.
It raises on any other. -/
def GoodOp (op : Term) : Prop :=
  (∃ k, op = .tuple #[.atom "read", k]) ∨ (∃ k v, op = .tuple #[.atom "write", k, v]) ∨
    ∃ k f t, op = .tuple #[.atom "cas", k, f, t]

/-- A command whose operation `Vsr.LawKv` executes. -/
def CmdGood (cmd : Term) : Prop := ∃ client request op, cmd = .tuple #[client, request, op] ∧ GoodOp op

/-- A state of `Vsr.LawKv`: a map whose data is a map. -/
def KvState (I : Term) : Prop := ∃ E D, I = .map E ∧ Bound "data" (.map E) (.map D)

theorem kv0_state : KvState kv0 := ⟨_, [], rfl, rfl⟩

/-- `Vsr.LawKv` executes an operation it knows, from any of its states. -/
theorem handle_commit_good {op I : Term} (good : GoodOp op) (state : KvState I) :
    ∃ I' x, Elixir.Vsr.LawKv.«handle_commit/2» op I = .ok (.tuple #[I', x]) ∧ KvState I' := by
  obtain ⟨E, D, rfl, data⟩ := state
  unfold Elixir.Vsr.LawKv.«handle_commit/2» Elixir.Vsr.LawKv.«apply_operation/2»
  simp only [show Term.getMapKeys [.atom "data"] (.map E) = [.map D] from data, Except.pure_eq_ok,
    Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound data]
  rcases good with ⟨k, rfl⟩ | ⟨k, v, rfl⟩ | ⟨k, f, t, rfl⟩
  · simp only [Except.ok_bind]
    split <;> simp only [Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound data]
      <;> exact ⟨_, _, rfl, _, D, rfl, Bound.put_same⟩
  · simp only [Erlang.maps.«put/3», Except.ok_bind, update_bound data]
    exact ⟨_, _, rfl, _, _, rfl, Bound.put_same⟩
  · simp only [Except.ok_bind]
    split <;> simp only [Except.ok_bind, Erlang.erlang.«==/2»] <;> split <;>
      simp only [Except.ok_bind, Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, Erlang.maps.«put/3»,
        update_bound data, Term.false, Except.pure_eq_ok] <;>
      first
        | exact ⟨_, _, rfl, _, _, rfl, Bound.put_same⟩
        | (rename_i no yes; split at no <;> simp_all [Term.true, Term.false])

/-- A run from a state of `Vsr.LawKv` of commands it executes ends in one. -/
theorem Exec.state : ∀ {I I' : Term} {C : List Term}, Exec I C I' → (∀ cmd ∈ C, CmdGood cmd) → KvState I →
    KvState I'
  | _, _, [], .nil _, _, st => st
  | _, _, _ :: _, .cons (I' := I₁) (op := op) step rest, good, st => by
    obtain ⟨client, q, op', same, good'⟩ := good _ List.mem_cons_self
    simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at same
    obtain ⟨-, -, rfl⟩ := same
    obtain ⟨I₂, x₂, h₂, st₂⟩ := handle_commit_good good' st
    rw [step] at h₂
    simp only [Except.ok.injEq, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at h₂
    obtain ⟨rfl, -⟩ := h₂
    exact Exec.state rest (fun cmd h => good cmd (List.mem_cons_of_mem _ h)) st₂

/-- The entries of a log whose commands `Vsr.LawKv` executes carry operations it executes. -/
theorem LogAbs.good : ∀ {m : Nat} {A a : List Term}, LogAbs m A a → (∀ cmd ∈ a, CmdGood cmd) →
    ∀ e ∈ A, ∀ op, Bound "operation" e op → GoodOp op
  | _, [], _, _, _, _, h, _, _ => by simp at h
  | _, _ :: _, cmd :: _, ⟨entry, rest⟩, good, e, h, op, hop => by
    rcases List.mem_cons.mp h with rfl | h
    · obtain ⟨client, q, op', -, -, -, hop', rfl⟩ := entry
      obtain rfl := bound_unique hop hop'
      obtain ⟨client', q', op'', same, good'⟩ := good _ List.mem_cons_self
      simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at same
      obtain ⟨-, -, rfl⟩ := same
      exact good'
    · exact LogAbs.good rest (fun x hx => good x (List.mem_cons_of_mem _ hx)) e h op hop
  | _, _ :: _, [], h, _, _, _, _, _ => h.elim

open Elixir.Vsr.Replica in
/-- Executing an entry runs its operation, and raises nothing if `Vsr.LawKv`
executes it from a state of its own. -/
theorem execute_ran (depth : Nat) {v : Term} {L : List Term} {O : Int} {C : Term} (base : Base v L O C)
    {e op : Term} (hop : Bound "operation" e op) (I : Term) :
    Ret (GoodOp op ∧ KvState I) (fun t => ∃ I' x, t = .tuple #[.tuple #[e, x], I'] ∧
        Elixir.Vsr.LawKv.«handle_commit/2» op I = .ok (.tuple #[I', x]))
      («execute/3» (disp (depth + 1)) v e I) := by
  unfold «execute/3»
  simp only [Except.pure_eq_ok, Except.ok_bind, disp, Erlang.program.«Elixir.Vsr.Replica:-execute/3-fun-0-/0».pure]
  unfold «-execute/3-fun-0-/3»
  dsimp only
  simp only [base.module, show Term.getMapKeys [.atom "operation"] e = [op] from hop, Except.pure_eq_ok,
    Except.ok_bind]
  rw [apply_handle_commit]
  have total := handle_commit_total op I
  cases h : Elixir.Vsr.LawKv.«handle_commit/2» op I with
  | error ex =>
    rw [h] at total
    simp only [Except.error_bind, Ret_error]
    refine ⟨by simpa using total, fun ⟨good, st⟩ => ?_⟩
    obtain ⟨_, _, h', -⟩ := handle_commit_good good st
    rw [h] at h'
    cases h'
  | ok t =>
    simp only [Except.ok_bind]
    split
    · simp only [Ret_ok]; exact ⟨_, _, rfl, rfl⟩
    · rename_i nm
      refine Ret.of_returns (by simp) fun ⟨good, st⟩ => ?_
      obtain ⟨I', x, h', -⟩ := handle_commit_good good st
      rw [h] at h'
      cases h'
      exact absurd rfl (nm I' x)

theorem mapfoldl_ran (d : Dispatcher) (f : Term) (fn : Erlang.erlang.«is_function/2» f (.integer 2) = .ok Term.true)
    (each : ∀ e op I, Bound "operation" e op → Ret (GoodOp op ∧ KvState I)
      (fun t => ∃ I' x, t = .tuple #[.tuple #[e, x], I'] ∧
        Elixir.Vsr.LawKv.«handle_commit/2» op I = .ok (.tuple #[I', x])) (d.pure f #[e, I])) :
    ∀ (l : List Term), (∀ e ∈ l, ∃ op, Bound "operation" e op) → ∀ I : Term,
      Ret ((∀ e ∈ l, ∀ op, Bound "operation" e op → GoodOp op) ∧ KvState I)
        (fun t => ∃ ys I', t = .tuple #[Term.list ys, I'] ∧ Ran I l ys I')
        (Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3» d (Term.list l) I f)
  | [], _, I => by
    unfold Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3»
    simp only [Term.list, fn, Except.guard_ok, Term.true, Ret_pure]
    exact ⟨[], I, rfl, .nil _⟩
  | x :: rest, ops, I => by
    unfold Elixir.Enum.«-map_reduce/3-lists^mapfoldl/2-/3»
    obtain ⟨op, hop⟩ := ops x List.mem_cons_self
    refine Ret.bind ((each x op I hop).weaken fun ⟨good, st⟩ => ⟨good x List.mem_cons_self op hop, st⟩)
      fun r ⟨I', res, hr, step⟩ => ?_
    subst hr
    simp only []
    refine Ret.bind ((mapfoldl_ran d f fn each rest (fun y hy => ops y (List.mem_cons_of_mem _ hy)) I').weaken
      fun ⟨good, st⟩ => ⟨fun e he => good e (List.mem_cons_of_mem _ he), ?_⟩) fun r' ⟨ys, I'', hr', ran⟩ => ?_
    · obtain ⟨I₂, x₂, h₂, st₂⟩ := handle_commit_good (good x List.mem_cons_self op hop) st
      rw [step] at h₂
      simp only [Except.ok.injEq, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at h₂
      obtain ⟨rfl, -⟩ := h₂
      exact st₂
    subst hr'
    simp only [Ret_pure]
    exact ⟨_ :: ys, I'', rfl, .cons hop step ran⟩

/-- Running the operations of numbered log entries after the committed
commands `P` executes their commands after `P`, and each result is the answer
to its entry's request. -/
theorem ran_exec : ∀ {m : Nat} {es cmds ys : List Term} {I I'' : Term} {P : List Term},
    LogAbs m es cmds → Ran I es ys I'' → Exec kv0 P I →
    Exec kv0 (P ++ cmds) I'' ∧ ∀ y ∈ ys, ∃ e x client q, y = .tuple #[e, x] ∧ e ∈ es ∧
      Bound "client_id" e client ∧ Bound "request_number" e q ∧ Answer client q x (P ++ cmds)
  | _, [], [], _, _, _, P, _, .nil _, exec => ⟨by simpa using exec, fun _ h => by simp at h⟩
  | m, e :: es, cmd :: cmds, _, I, I'', P, ⟨entry, rest⟩, .cons (I' := I') (op := op) (x := x) hop step ran, exec => by
    obtain ⟨client, q, op', -, hc, hq, hop', rfl⟩ := entry
    obtain rfl := bound_unique hop hop'
    have exec' : Exec kv0 (P ++ [.tuple #[client, q, op]]) I' := exec.append (.cons step (.nil _))
    obtain ⟨all, answers⟩ := ran_exec rest ran exec'
    rw [List.append_assoc, List.singleton_append] at all
    refine ⟨all, fun y hy => ?_⟩
    rcases List.mem_cons.mp hy with rfl | hy
    · refine ⟨e, x, client, q, rfl, List.mem_cons_self, hc, hq, P.length, client, op, I, I', ?_,
        compareExact_self' client, ?_, step⟩
      · simp
      · simpa using exec
    · obtain ⟨e', x', client', q', rfl, he', hc', hq', answer⟩ := answers y hy
      rw [List.append_assoc, List.singleton_append] at answer
      exact ⟨e', x', client', q', rfl, List.mem_cons_of_mem _ he', hc', hq', answer⟩
  | _, [], _ :: _, _, _, _, _, h, _, _ => h.elim
  | _, _ :: _, [], _, _, _, _, h, _, _ => h.elim

theorem LogAbs.ops : ∀ {m : Nat} {A a : List Term}, LogAbs m A a → ∀ e ∈ A, ∃ op, Bound "operation" e op
  | _, [], _, _, _, h => by simp at h
  | _, _ :: _, _ :: _, ⟨entry, rest⟩, e, h => by
    rcases List.mem_cons.mp h with rfl | h
    · obtain ⟨_, _, op, -, -, -, hop, -⟩ := entry
      exact ⟨op, hop⟩
    · exact LogAbs.ops rest e h
  | _, _ :: _, [], h, _, _ => h.elim

theorem Keeps.mono {ks ks' : List String} {v v' : Term} (keeps : Keeps ks v v') (sub : ∀ k ∈ ks, k ∈ ks') :
    Keeps ks' v v' := fun k hk x h => keeps k (fun h' => hk (sub k h')) x h

theorem Answer.congr {a b q x : Term} {C : List Term} (same : Same a b) (answer : Answer b q x C) :
    Answer a q x C := by
  obtain ⟨i, client', op, I, I', at_i, same', exec, step⟩ := answer
  exact ⟨i, client', op, I, I', at_i, Term.compareExact_eq_trans same same', exec, step⟩

/-- An effect that is neither a send nor a write, and, if a REPLY, one that
`R` allows. -/
def Emits (R : Term → Term → Prop) (x : Term) : Prop :=
  (∀ to m, x ≠ .tuple #[.atom "send", to, m]) ∧ (∀ D W, x ≠ .tuple #[.atom "persist", D, W]) ∧
    ∀ client m, x = .tuple #[.atom "reply", client, m] →
      Bound "__struct__" m (.atom "Elixir.Vsr.Message.Reply") → R client m

theorem NotSend.emits {x : Term} (R : Term → Term → Prop) (h : NotSend x) : Emits R x :=
  ⟨h.1, h.2.1, fun client m eq struct => absurd struct (h.2.2 client m eq)⟩

/-- `v'` is `v` with only the keys `ks` changed, and effects added that `Emits R`. -/
def Loud (R : Term → Term → Prop) (ks : List String) (v v' : Term) : Prop :=
  Keeps ("effects" :: ks) v v' ∧
    ∀ L, Bound "effects" v (Term.list L) → ∃ X, Bound "effects" v' (Term.list (X ++ L)) ∧ ∀ x ∈ X, Emits R x

theorem Quiet.loud {ks : List String} {v v' : Term} (R : Term → Term → Prop) (q : Quiet ks v v') :
    Loud R ks v v' :=
  ⟨q.1, fun L h => by
    obtain ⟨X, h', n⟩ := q.2 L h
    exact ⟨X, h', fun x hx => (n x hx).emits R⟩⟩

theorem Loud.trans {R : Term → Term → Prop} {ks : List String} {u v w : Term} (a : Loud R ks u v)
    (b : Loud R ks v w) : Loud R ks u w := by
  refine ⟨fun k hk x h => b.1 k hk x (a.1 k hk x h), fun L h => ?_⟩
  obtain ⟨X, h1, n1⟩ := a.2 L h
  obtain ⟨Y, h2, n2⟩ := b.2 _ h1
  refine ⟨Y ++ X, by rw [List.append_assoc]; exact h2, fun x hx => ?_⟩
  rcases List.mem_append.mp hx with hx | hx
  · exact n2 x hx
  · exact n1 x hx

theorem Loud.mono {R : Term → Term → Prop} {ks ks' : List String} {v v' : Term} (loud : Loud R ks v v')
    (sub : ∀ k ∈ ks, k ∈ ks') : Loud R ks' v v' :=
  ⟨Keeps.mono loud.1 fun k hk => by
    rcases List.mem_cons.mp hk with rfl | hk
    · exact List.mem_cons_self
    · exact List.mem_cons_of_mem _ (sub k hk), loud.2⟩

theorem SendsOk.emits {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} {C : List Term}
    {x : Term} (ok : SendsOk ids L msgs C) (h : Emits (fun client m => Answers client m C) x) :
    SendsOk ids (x :: L) msgs C :=
  ⟨fun to m hm => by
    rcases List.mem_cons.mp hm with hm | hm
    · exact absurd hm.symm (h.1 to m)
    · exact ok.1 to m hm,
   fun D W hm => by
    rcases List.mem_cons.mp hm with hm | hm
    · exact h.2.1 D W hm.symm
    · exact ok.2.1 D W hm,
   fun client m hm struct => by
    rcases List.mem_cons.mp hm with hm | hm
    · exact h.2.2 client m hm.symm struct
    · exact ok.2.2 client m hm struct⟩

theorem SendsOk.loud {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} {C : List Term} :
    ∀ {X : List Term}, SendsOk ids L msgs C → (∀ x ∈ X, Emits (fun client m => Answers client m C) x) →
      SendsOk ids (X ++ L) msgs C
  | [], ok, _ => ok
  | x :: X, ok, loud => (SendsOk.loud ok fun y h => loud y (List.mem_cons_of_mem _ h)).emits
      (loud x List.mem_cons_self)

/-- A replica reached from `v₀` changing only `ks`, with effects `R` allows. -/
def LB (v₀ : Term) (L : List Term) (O : Int) (C : Term) (R : Term → Term → Prop) (ks : List String) (v : Term) :
    Prop :=
  Base v L O C ∧ Loud R ks v₀ v

theorem emit_lb {v₀ v : Term} {L : List Term} {O : Int} {C : Term} {R : Term → Term → Prop} {ks : List String}
    (holds : LB v₀ L O C R ks v) {x : Term} (emits : Emits R x) :
    Yields (LB v₀ L O C R ks) (Elixir.Vsr.Replica.«emit/2» v x) := by
  obtain ⟨base, q⟩ := holds
  obtain ⟨E, rfl⟩ := base.map
  obtain ⟨Ef, effects⟩ := base.effects
  rw [emit_eq effects, Yields_ok]
  refine ⟨base.put_effects _, q.trans ⟨fun k hk y h => h.put fun eq => hk (eq ▸ List.mem_cons_self),
    fun L' h => ⟨[x], ?_, by simpa using emits⟩⟩⟩
  rw [← list_inj (bound_unique effects h)]
  exact Bound.put_same

/-- The REPLY a primary sends for an executed entry. -/
def replyMap (w q x : Term) : Term :=
  .map [(.atom "__struct__", .atom "Elixir.Vsr.Message.Reply"), (.atom "view", w), (.atom "request_number", q),
    (.atom "result", x)]

open Elixir.Vsr.Replica in
theorem emit_replies_lb (depth : Nat) {v₀ v : Term} {L : List Term} {O : Int} {C : Term}
    {R : Term → Term → Prop} {ks : List String} (holds : LB v₀ L O C R ks v) (executed : List Term)
    (each : ∀ y ∈ executed, ∃ e x client q, y = .tuple #[e, x] ∧ Bound "client_id" e client ∧
      Bound "request_number" e q ∧ ∀ w, R client (replyMap w q x)) :
    Returns (LB v₀ L O C R ks) («emit_replies/2» (disp depth) v (Term.list executed)) := by
  unfold «emit_replies/2»
  simp only [Except.pure_eq_ok, Except.ok_bind]
  refine reduce_list_mem _ (fun _ a => LB v₀ L O C R ks a) _ executed (fun done y a hy holds => ?_) v holds
  obtain ⟨e, x, client, q, rfl, hc, hq, ok⟩ := each y hy
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-emit_replies/2-fun-0-/2».pure]
  unfold «-emit_replies/2-fun-0-/2»
  simp only [show Term.getMapKeys [.atom "client_id"] e = [client] from hc,
    show Term.getMapKeys [.atom "request_number"] e = [q] from hq, Except.pure_eq_ok, Except.ok_bind]
  unfold «emit_reply/4»
  obtain ⟨_, rfl⟩ := holds.1.map
  read
  refine Yields.returns <| emit_lb holds ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h, fun client' m h _ => ?_⟩
  simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, true_and, and_true] at h
  obtain ⟨rfl, rfl⟩ := h
  exact ok _

open Elixir.Vsr.Replica in
theorem emit_replies_yields (depth : Nat) {v₀ v : Term} {L : List Term} {O : Int} {C : Term}
    {R : Term → Term → Prop} {ks : List String} (holds : LB v₀ L O C R ks v) (executed : List Term)
    {w : Term} (view : Bound "view_number" v₀ w) (kept : "view_number" ∉ "effects" :: ks)
    (each : ∀ y ∈ executed, ∃ e x client q, y = .tuple #[e, x] ∧ Bound "client_id" e client ∧
      Bound "request_number" e q ∧ ∀ w, R client (replyMap w q x)) :
    Yields (LB v₀ L O C R ks) («emit_replies/2» (disp depth) v (Term.list executed)) := by
  unfold «emit_replies/2»
  simp only [Except.pure_eq_ok, Except.ok_bind]
  refine (ret_reduce_list_mem (G := True) _ (fun _ a => LB v₀ L O C R ks a) _ rfl executed
    (fun done y a hy holds => ?_) v holds).yields trivial
  obtain ⟨e, x, client, q, rfl, hc, hq, ok⟩ := each y hy
  simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-emit_replies/2-fun-0-/2».pure]
  unfold «-emit_replies/2-fun-0-/2»
  simp only [show Term.getMapKeys [.atom "client_id"] e = [client] from hc,
    show Term.getMapKeys [.atom "request_number"] e = [q] from hq, Except.pure_eq_ok, Except.ok_bind]
  unfold «emit_reply/4»
  have hw : Bound "view_number" a w := holds.2.1 _ kept _ view
  obtain ⟨_, rfl⟩ := holds.1.map
  simp only [show Term.getMapKeys [.atom "view_number"] (.map _) = [w] from hw, Except.pure_eq_ok, Except.ok_bind]
  refine Yields.ret <| emit_lb holds ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h, fun client' m h _ => ?_⟩
  simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, true_and, and_true] at h
  obtain ⟨rfl, rfl⟩ := h
  exact ok _

/-- What executing committed operations needs to raise nothing: the state
machine executes the commands of the log, the primary can be told, the view
is bound for REPLYs, and whether to reply is a boolean. -/
def StrictCommit (d : Dispatcher) (v : Term) (cmds : List Term) (reply : Term) : Prop :=
  (∀ cmd ∈ cmds, CmdGood cmd) ∧ (∃ x, Elixir.Vsr.Replica.«primary?/1» d v = .ok x) ∧
    (∃ w, Bound "view_number" v w) ∧ (reply = Term.true ∨ reply = Term.false)

open Elixir.Vsr.Replica in
/-- Executing the committed operations up to `n`, from the commit-number `C`
(§5.4, §5.5): the state machine becomes the commands committed up to
`max C n` executed from its start, the client table records each result,
which is the answer to its request, and every REPLY sent is such an
answer. Nothing else changes. -/
theorem apply_committed_exec (depth : Nat) {v : Term} {L cmds : List Term} {O : Int} {C : Nat}
    {T : List (Term × Term)} (base : Base v L O (.integer C)) (logAbs : LogAbs 1 L cmds)
    (bound : Bound "client_table" v (.map T)) (ok : TableOk T L) (exec : ExecOk v (cmds.take C)) (n : Nat)
    (within : n ≤ L.length) (reply : Term) {G : Prop} (strict : G → StrictCommit (disp (depth + 2)) v cmds reply) :
    Ret G (fun v' => Base v' L O (.integer (max C n)) ∧
        Loud (fun client m => Answers client m (cmds.take (max C n))) committedKeys v v' ∧
        (∃ T', Bound "client_table" v' (.map T') ∧ TableOk T' L) ∧ ExecOk v' (cmds.take (max C n)))
      («apply_committed_operations/3» (disp (depth + 2)) v (.integer n) reply) := by
  obtain ⟨entries, rfl⟩ := base.map
  obtain ⟨T₀, I, tb₀, inner₀, exec₀, answers₀⟩ := exec
  obtain rfl : T₀ = T := by
    have := bound_unique tb₀ bound
    simpa using this
  unfold «apply_committed_operations/3»
  dsimp only
  have commit := bound_iff.mp base.commit
  simp only [Erlang.erlang.«map_get/2», commit, Erlang.erlang.«=</2_integers», Except.ok_bind,
    Except.tryWith_ok, Except.pure_eq_ok]
  by_cases small : (n : Int) ≤ C
  · simp only [small, ↓reduceIte, Except.guard_ok, Term.true, Ret_ok]
    simp only [show max (C : Int) (n : Int) = C by omega, show max C n = C by omega]
    exact ⟨base, (Quiet.refl _ _).loud _, ⟨T₀, bound, ok⟩, ⟨T₀, I, tb₀, inner₀, exec₀, answers₀⟩⟩
  simp only [small, ↓reduceIte, Except.guard_ok, Term.false]
  simp only [base.log, base.commit, Except.pure_eq_ok, Except.ok_bind]
  simp only [show max (C : Int) (n : Int) = n by omega, show max C n = n by omega]
  have le : C ≤ n := by omega
  -- The newly committed entries: the slice of the log after the first `C`, up to `n`.
  have sliceAbs : LogAbs (1 + C) ((L.drop C).take (n - C)) ((cmds.drop C).take (n - C)) :=
    (logAbs.drop C).take (n - C)
  have range : «log_entries_range/3» (disp (depth + 2)) (Term.list L) (.integer (C + 1)) (.integer n) =
      .ok (Term.list ((L.drop C).take (n - C))) := by
    unfold «log_entries_range/3»
    simp only [Except.pure_eq_ok, Except.ok_bind]
    unfold Elixir.Enum.«filter/2»
    simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
    rw [filter_list_prop _ _ (InRange (C + 1) n) L fun x hx => ?_, filter_slice logAbs le]
    obtain ⟨k, num, -, -⟩ := logAbs.numbered x hx
    rw [range_fun _ num]
    congr 2
    apply decide_eq_decide.mpr
    constructor
    · intro h; exact ⟨k, num, by omega, by omega⟩
    · rintro ⟨k', num', lo, hi⟩
      have := bound_unique num num'
      simp only [Term.integer.injEq] at this
      omega
  simp only [Erlang.erlang.«+/2_integers», Except.ok_bind, range,
    show Term.getMapKeys [.atom "inner"] (.map entries) = [I] from inner₀]
  -- The state machine runs the slice's operations.
  refine Ret.bind (Q := fun t => ∃ ys I', t = .tuple #[Term.list ys, I'] ∧
      Ran I ((L.drop C).take (n - C)) ys I') ?_ fun r ⟨ys, I', hr, ran⟩ => ?_
  · unfold Elixir.Enum.«map_reduce/3»
    simp only [Erlang.erlang.«is_list/1_list», Except.guard_ok, Term.true]
    refine (mapfoldl_ran _ _ rfl (fun e op J hop => ?_) _ sliceAbs.ops I).weaken fun g => ⟨?_, ?_⟩
    rotate_left
    · exact sliceAbs.good fun x hx => (strict g).1 x (List.mem_of_mem_drop (List.mem_of_mem_take hx))
    · exact exec₀.state (fun x hx => (strict g).1 x (List.mem_of_mem_take hx)) kv0_state
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-0-/2».pure]
    unfold «-apply_committed_operations/3-fun-0-/3»
    exact execute_ran depth base hop J
  subst hr
  have hcmds : cmds.take C ++ (cmds.drop C).take (n - C) = cmds.take n := by
    rw [← List.take_add]; congr 1; omega
  obtain ⟨execN, answersN⟩ := ran_exec sliceAbs ran exec₀
  rw [hcmds] at execN answersN
  simp only [show Term.getMapKeys [.atom "client_table"] (.map entries) = [.map T₀] from bound,
    Except.pure_eq_ok, Except.ok_bind]
  -- The client table records each result.
  refine Ret.bind (ret_reduce_list_mem _ (fun _ a => ∃ T', a = .map T' ∧ TableOk T' L ∧ ∀ kv ∈ T', kv ∈ T₀ ∨
      ∃ client q x, kv.2 = .tuple #[q, .tuple #[.atom "executed", x]] ∧ Same client kv.1 ∧
        Answer client q x (cmds.take n)) _ rfl ys (fun done y a hy ⟨A, ha, okA, memA⟩ => ?_) _
      ⟨T₀, rfl, ok, fun kv h => .inl h⟩) fun t ⟨T', ht, ok', memT'⟩ => ?_
  · subst ha
    obtain ⟨e, x, client, q, rfl, he, hc, hq, answer⟩ := answersN y hy
    simp only [disp, Erlang.program.«Elixir.Vsr.Replica:-apply_committed_operations/3-fun-1-/2».pure]
    unfold «-apply_committed_operations/3-fun-1-/2»
    have heL : e ∈ L := List.mem_of_mem_drop (List.mem_of_mem_take he)
    refine Yields.ret <| (record_result_ok okA heL x hc hq).mono fun t ⟨T'', ht, ok'', mem''⟩ => ⟨T'', ht, ok'', fun kv hkv => ?_⟩
    rcases mem'' kv hkv with h | ⟨h2, same⟩
    · exact memA kv h
    · exact .inr ⟨client, q, x, h2, same, answer⟩
  subst ht
  simp only [Erlang.erlang.«is_map/1», Except.guard_ok, Term.true, update_bound base.commit, Except.ok_bind]
  have updated := update_bound (y := I') (inner₀.put (k := "inner") (s := "commit_number") (y := .integer n)
    (by decide))
  have table' : Bound "client_table"
      (.map (Term.mapPut (.atom "inner") I' (Term.mapPut (.atom "commit_number") (.integer n) entries)))
      (.map T₀) := (bound.put (by decide)).put (by decide)
  simp only [updated, Except.ok_bind, update_bound table']
  let v₁ := Term.map (Term.mapPut (.atom "client_table") (.map T')
    (Term.mapPut (.atom "inner") I' (Term.mapPut (.atom "commit_number") (.integer n) entries)))
  let R : Term → Term → Prop := fun client m => Answers client m (cmds.take n)
  have quiet₁ : Quiet committedKeys (.map entries) v₁ :=
    ((Quiet.put (by simp [committedKeys])).trans (Quiet.put (by simp [committedKeys]))).trans
      (Quiet.put (by simp [committedKeys]))
  have holds₁ : LB v₁ L O (.integer n) R [] v₁ :=
    ⟨((base.put_commit _).put (by decide)).put_table T', (Quiet.refl _ _).loud _⟩
  have tb₁ : Bound "client_table" v₁ (.map T') := Bound.put_same
  have inner₁ : Bound "inner" v₁ I' := Bound.put_same.put (by decide)
  have finish : ∀ v', LB v₁ L O (.integer n) R [] v' →
      Base v' L O (.integer n) ∧ Loud R committedKeys (.map entries) v' ∧
        (∃ T'', Bound "client_table" v' (.map T'') ∧ TableOk T'' L) ∧ ExecOk v' (cmds.take n) := by
    intro v' ⟨base', loud⟩
    refine ⟨base', (quiet₁.loud R).trans (loud.mono (by simp)), ⟨T', loud.1 _ (by simp) _ tb₁, ok'⟩,
      ⟨T', I', loud.1 _ (by simp) _ tb₁, loud.1 _ (by simp) _ inner₁, execN, fun key q x h => ?_⟩⟩
    rcases memT' _ h with h | ⟨client, q', x', h2, same, answer⟩
    · exact (answers₀ key q x h).mono ⟨_, hcmds⟩
    · simp only [Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true, true_and] at h2
      obtain ⟨rfl, rfl⟩ := h2
      exact answer.congr (Term.compareExact_eq_symm same)
  -- A primary replies to each client.
  refine Ret.bind (Q := fun _ => True) (Ret.of_returns (andAlso_total _ (by simp) (primary?_total _ base))
    fun g => ?_) fun _ _ => ?_
  · obtain ⟨-, ⟨x, hx⟩, -, hb⟩ := strict g
    intro e he
    rcases hb with rfl | rfl <;> simp [hx, Except.andAlso, Term.true, Term.false] at he
  try simp only [Except.guard_ok]
  have each : ∀ y ∈ ys, ∃ e x client q, y = .tuple #[e, x] ∧ Bound "client_id" e client ∧
      Bound "request_number" e q ∧ ∀ w, R client (replyMap w q x) := fun y hy => by
    obtain ⟨e, x, client, q, rfl, -, hc, hq, answer⟩ := answersN y hy
    exact ⟨e, x, client, q, rfl, hc, hq, fun w => ⟨q, x, by simp [replyMap, Bound, Term.getMapKeys_map,
      Term.mapLookup], by simp [replyMap, Bound, Term.getMapKeys_map, Term.mapLookup], answer⟩⟩
  split
  · simpa using finish _ holds₁
  · refine ⟨(emit_replies_lb _ holds₁ ys each).mono finish, fun g => ?_⟩
    obtain ⟨-, -, ⟨w, view⟩, -⟩ := strict g
    exact (emit_replies_yields _ holds₁ ys (((view.put (by decide)).put (by decide)).put (by decide))
      (by decide) each).mono finish

open Elixir.Vsr.Replica in
theorem apply_committed2_exec (depth : Nat) {v : Term} {L cmds : List Term} {O : Int} {C : Nat}
    {T : List (Term × Term)} (base : Base v L O (.integer C)) (logAbs : LogAbs 1 L cmds)
    (bound : Bound "client_table" v (.map T)) (ok : TableOk T L) (exec : ExecOk v (cmds.take C)) (n : Nat)
    (within : n ≤ L.length) {G : Prop} (strict : G → StrictCommit (disp (depth + 2)) v cmds Term.true) :
    Ret G (fun v' => Base v' L O (.integer (max C n)) ∧
        Loud (fun client m => Answers client m (cmds.take (max C n))) committedKeys v v' ∧
        (∃ T', Bound "client_table" v' (.map T') ∧ TableOk T' L) ∧ ExecOk v' (cmds.take (max C n)))
      («apply_committed_operations/2» (disp (depth + 2)) v (.integer n)) := by
  unfold «apply_committed_operations/2»
  exact apply_committed_exec depth base logAbs bound ok exec n within _ strict

/-- The state machine kept, and the client table rewritten without recording
results, keep it agreeing with the same committed commands. -/
theorem ExecOk.transfer {v v' : Term} {C : List Term} {T T' : List (Term × Term)} (exec : ExecOk v C)
    (inner : ∀ I, Bound "inner" v I → Bound "inner" v' I) (tb : Bound "client_table" v (.map T))
    (tb' : Bound "client_table" v' (.map T')) (from' : FromTable T T') : ExecOk v' C := by
  obtain ⟨T₀, I, tb₀, inner₀, exec₀, answers₀⟩ := exec
  obtain rfl : T₀ = T := by simpa using bound_unique tb₀ tb
  refine ⟨T', I, tb', inner I inner₀, exec₀, fun key q x h => ?_⟩
  rcases from' _ h with ⟨e, he, h2, same⟩ | ⟨q', h2⟩
  · obtain ⟨k, val⟩ := e
    simp only at h2 same
    subst h2
    exact (answers₀ k q x he).congr same
  · simp at h2

/-- Changing neither the state machine nor the client table keeps them
agreeing with the same committed commands. -/
theorem ExecOk.keep {v v' : Term} {C : List Term} {ks : List String} (exec : ExecOk v C)
    (keeps : Keeps ks v v') (apart : "inner" ∉ ks ∧ "client_table" ∉ ks := by decide) : ExecOk v' C := by
  obtain ⟨T, I, tb, inner, exec₀, answers⟩ := exec
  exact ⟨T, I, keeps _ apart.2 _ tb, keeps _ apart.1 _ inner, exec₀, answers⟩

theorem ExecOk.put {E : List (Term × Term)} {C : List Term} {k : String} {y : Term} (exec : ExecOk (.map E) C)
    (apart : k ≠ "inner" ∧ k ≠ "client_table" := by decide) : ExecOk (.map (Term.mapPut (.atom k) y E)) C := by
  obtain ⟨T, I, tb, inner, exec₀, answers⟩ := exec
  exact ⟨T, I, tb.put apart.2, inner.put apart.1, exec₀, answers⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
