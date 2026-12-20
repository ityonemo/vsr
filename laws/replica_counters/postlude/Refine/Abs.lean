module

public import Refine.Yields
public import Vrr.Model
public import Refine.Commands

@[expose] public section

/-!
# Refinement of `Vsr.Replica.step/2` by the model `Vrr`

A replica term corresponds to a `Vrr.ProcState` (`Abs`), and a message term
to a `Vrr.Msg` (`MsgAbs`). A step of the code refines the model when, from
any system whose replica `p` is in the corresponding state and whose network
holds the message the step handles, some sequence of model steps of `p`
reaches a system in which `p` corresponds to the stepped replica and the
network holds every modelled message the step sends (`Refines`).

A model command is the term `{client_id, request_number, operation}` of a log
entry or a PREPARE. Replicas are named by `ids`, which takes the model's
replica numbers to the code's node ids, and the code computes the primary of
every view as the model does (`Named`).
-/

open Lynx

namespace Elixir.Vsr.Laws.ReplicaCountersTest.Refine

open Elixir.Vsr.Laws.ReplicaCountersTest

noncomputable instance : DecidableEq Term := fun a b => Classical.propDecidable (a = b)

/-- The atom of a model status. -/
def statusTerm : Vrr.Status → Term
  | .normal => .atom "normal"
  | .viewChange => .atom "view_change"
  | .recovering => .atom "recovering"

/-- The atom of a boolean. -/
def boolTerm : Bool → Term
  | true => .atom "true"
  | false => .atom "false"

/-- A log entry or PREPARE `e` numbered `n`, carrying the command `cmd`. -/
def Entry (n : Nat) (e cmd : Term) : Prop :=
  ∃ client request op, Bound "op_number" e (.integer n) ∧ Bound "client_id" e client ∧
    Bound "request_number" e request ∧ Bound "operation" e op ∧ cmd = .tuple #[client, request, op]

/-- The entries `es`, numbered from `n` on, carry the commands `cmds`. -/
def LogAbs : Nat → List Term → List Term → Prop
  | _, [], [] => True
  | n, e :: es, cmd :: cmds => Entry n e cmd ∧ LogAbs (n + 1) es cmds
  | _, _, _ => False

/-- The state machine as `Vsr.LawKv.init/1` gives it, with no peers. -/
def kv0 : Term :=
  .map [(.atom "__struct__", .atom "Elixir.Vsr.LawKv"), (.atom "data", .map []), (.atom "peers", .map [])]

/-- The state machine, from `I`, executes the operations of the commands `C`
in turn and ends in `I'` (§5.4). -/
inductive Exec : Term → List Term → Term → Prop
  | nil (I : Term) : Exec I [] I
  | cons {I I' I'' client q op x : Term} {C : List Term} :
      Elixir.Vsr.LawKv.«handle_commit/2» op I = .ok (.tuple #[I', x]) → Exec I' C I'' →
      Exec I (.tuple #[client, q, op] :: C) I''

/-- `client` and `client'` are the same term, to `=:=`. -/
def Same (a b : Term) : Prop := Term.compareExact (Term.fuel a b) a b = .eq

/-- `x` is the answer to request `q` of `client` at its place in the
committed commands `C`: the result of its operation, executed after every
command before it, from the state machine's start. -/
def Answer (client q x : Term) (C : List Term) : Prop :=
  ∃ (i : Nat) (client' op I I' : Term), C[i]? = some (.tuple #[client', q, op]) ∧ Same client client' ∧
    Exec kv0 (C.take i) I ∧ Elixir.Vsr.LawKv.«handle_commit/2» op I = .ok (.tuple #[I', x])

/-- The state machine `r` holds and its client table's results agree with the
committed commands `C`: the state machine is `C` executed from its start, and
each recorded result is the answer to its request (§5.4, §6.5). -/
def ExecOk (r : Term) (C : List Term) : Prop :=
  ∃ T I, Bound "client_table" r (.map T) ∧ Bound "inner" r I ∧ Exec kv0 C I ∧
    ∀ key q x, (key, .tuple #[q, .tuple #[.atom "executed", x]]) ∈ T → Answer key q x C

/-- The client table `T` of the log `L` (§4, §6.5 of SPECIFICATION.md): each
client's record is its latest request number and either `:pending` or the
result of executing it, and covers every request of the client in the log. -/
def TableOk (T : List (Term × Term)) (L : List Term) : Prop :=
  (∀ key v, Term.mapLookup T key = some v → ∃ rec res : Term, v = .tuple #[rec, res] ∧
    (res = .atom "pending" ∨ ∃ x, res = .tuple #[.atom "executed", x])) ∧
  (∀ e ∈ L, ∃ client q rec res : Term, Bound "client_id" e client ∧ Bound "request_number" e q ∧
    Term.mapLookup T client = some (.tuple #[rec, res]) ∧ Erlang.erlang.«=</2» q rec = .ok Term.true)

/-- The replica term `r` is in the model state `ps`. The model's `nonce`
belongs to the paper's recovery, which the code replaces (§8). -/
structure Abs (r : Term) (ps : Vrr.ProcState Term) : Prop where
  view : Bound "view_number" r (.integer ps.viewNum)
  status : Bound "status" r (statusTerm ps.status)
  live : ps.status ≠ .recovering
  log : ∃ L, Bound "log" r (Term.list L) ∧ LogAbs 1 L ps.log
  commit : Bound "commit_number" r (.integer ps.commitNum)
  lnv : Bound "last_normal_view" r (.integer ps.lastNormalView)
  dvc : Bound "do_view_change_sent" r (boolTerm ps.dvcSent)
  /-- Not of the model: the op-number is the log's length. -/
  op : Bound "op_number" r (.integer ps.log.length)
  /-- Not of the model: the client table agrees with the log (§6.5). -/
  table : ∃ T L, Bound "client_table" r (.map T) ∧ Bound "log" r (Term.list L) ∧ TableOk T L
  /-- Not of the model: the state machine and the results in the client
  table agree with the committed commands. -/
  exec : ExecOk r (Vrr.committed ps)

variable {c : Vrr.Config} {A : Term → Prop}

/-- The message term `m`, sent to `to`, is the model message `M`. -/
def MsgAbs (ids : Vrr.Replica c → Term) (to m : Term) (M : Vrr.Msg Term) : Prop :=
  (∃ (v : Nat) (cmd : Term) (n k : Nat), Bound "__struct__" m (.atom "Elixir.Vsr.Message.Prepare") ∧
      Bound "view" m (.integer v) ∧ Entry n m cmd ∧ Bound "commit_number" m (.integer k) ∧
      M = .prepare v cmd n k) ∨
  (∃ v n : Nat, ∃ q : Vrr.Replica c, Bound "__struct__" m (.atom "Elixir.Vsr.Message.PrepareOk") ∧
      Bound "view" m (.integer v) ∧ Bound "op_number" m (.integer n) ∧ Bound "replica" m (ids q) ∧
      M = .prepareOk v n q.val) ∨
  (∃ v k : Nat, Bound "__struct__" m (.atom "Elixir.Vsr.Message.Commit") ∧
      Bound "view" m (.integer v) ∧ Bound "commit_number" m (.integer k) ∧ M = .commit v k) ∨
  (∃ v : Nat, ∃ q : Vrr.Replica c, Bound "__struct__" m (.atom "Elixir.Vsr.Message.StartViewChange") ∧
      Bound "view" m (.integer v) ∧ Bound "replica" m (ids q) ∧ M = .startViewChange v q.val) ∨
  (∃ (v : Nat) (L cmds : List Term) (lnv k : Nat), ∃ q : Vrr.Replica c,
      Bound "__struct__" m (.atom "Elixir.Vsr.Message.DoViewChange") ∧
      Bound "view" m (.integer v) ∧ Bound "log" m (Term.list L) ∧ LogAbs 1 L cmds ∧
      Bound "op_number" m (.integer cmds.length) ∧ Bound "last_normal_view" m (.integer lnv) ∧
      Bound "commit_number" m (.integer k) ∧ Bound "from" m (ids q) ∧
      M = .doViewChange v cmds lnv k q.val) ∨
  (∃ (v : Nat) (L cmds : List Term) (k : Nat), Bound "__struct__" m (.atom "Elixir.Vsr.Message.StartView") ∧
      Bound "view" m (.integer v) ∧ Bound "log" m (Term.list L) ∧ LogAbs 1 L cmds ∧
      Bound "op_number" m (.integer cmds.length) ∧ Bound "commit_number" m (.integer k) ∧
      M = .startView v cmds k) ∨
  (∃ v n : Nat, ∃ q : Vrr.Replica c, Bound "__struct__" m (.atom "Elixir.Vsr.Message.GetState") ∧
      Bound "view" m (.integer v) ∧ Bound "op_number" m (.integer n) ∧ Bound "sender" m (ids q) ∧
      M = .getState v n q.val) ∨
  (∃ (v : Nat) (L cmds : List Term) (n k : Nat), ∃ q : Vrr.Replica c, Bound "__struct__" m (.atom "Elixir.Vsr.Message.NewState") ∧
      Bound "view" m (.integer v) ∧ Bound "log" m (Term.list L) ∧ LogAbs (n - cmds.length + 1) L cmds ∧
      Bound "op_number" m (.integer n) ∧ Bound "commit_number" m (.integer k) ∧ to = ids q ∧
      M = .newState v cmds n k q.val)

/-- What the replica `r` of `p` remembers of its view are messages of that
view in the network of `s`: the senders of START-VIEW-CHANGE (§6.2), each
once and none of them `p`; the op-numbers of backups' PREPARE-OKs (§5.4); and
the DO-VIEW-CHANGEs, each under its sender (§6.3). -/
structure Mem (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r : Term) (s : Vrr.Sys c Term) : Prop where
  svcs : ∃ Q : List (Vrr.Replica c), Bound "start_view_changes" r (Term.list (Q.map ids)) ∧ Q.Nodup ∧
    ∀ q ∈ Q, q ≠ p ∧ .startViewChange (s.procs p).viewNum q.val ∈ s.msgs
  oks : ∃ O, Bound "prepare_oks" r (.map O) ∧ ∀ kv ∈ O, ∃ (q : Vrr.Replica c) (n : Nat),
    kv = (ids q, .integer n) ∧ q ≠ p ∧ .prepareOk (s.procs p).viewNum n q.val ∈ s.msgs
  dvcs : ∃ D, Bound "do_view_changes" r (.map D) ∧ ∀ kv ∈ D, ∃ (q : Vrr.Replica c) (log : List Term)
    (lnv k : Nat), kv.1 = ids q ∧ MsgAbs ids (ids p) kv.2 (.doViewChange (s.procs p).viewNum log lnv k q.val) ∧
    .doViewChange (s.procs p).viewNum log lnv k q.val ∈ s.msgs

/-- The message kinds the model has. REQUEST, REPLY and the request-number
exchange are not modelled: the model leaves clients out. -/
def modelled : List String :=
  ["Elixir.Vsr.Message.Prepare", "Elixir.Vsr.Message.PrepareOk", "Elixir.Vsr.Message.Commit",
    "Elixir.Vsr.Message.StartViewChange", "Elixir.Vsr.Message.DoViewChange",
    "Elixir.Vsr.Message.StartView", "Elixir.Vsr.Message.GetState", "Elixir.Vsr.Message.NewState"]

/-- Every modelled message among the effects `effs` is in the network `msgs`. -/
def Sent (ids : Vrr.Replica c → Term) (effs : Term) (msgs : List (Vrr.Msg Term)) (C : List Term) : Prop :=
  ∃ E, effs = Term.list E ∧ (∀ to m, Term.tuple #[.atom "send", to, m] ∈ E →
    ∀ tag ∈ modelled, Bound "__struct__" m (.atom tag) → ∃ M, MsgAbs ids to m M ∧ M ∈ msgs) ∧
    ∀ client m, Term.tuple #[.atom "reply", client, m] ∈ E →
      Bound "__struct__" m (.atom "Elixir.Vsr.Message.Reply") → (∃ q x, Bound "request_number" m q ∧
        Bound "result" m x ∧ Answer client q x C)

/-- Some number of model steps of replica `p`, bringing in only commands `A`
allows: only a client's request brings in a command. -/
inductive Steps (A : Term → Prop) (p : Vrr.Replica c) : Vrr.Sys c Term → Vrr.Sys c Term → Prop where
  | refl {s} : Steps A p s s
  | step {s s' s''} : Vrr.Step p s s' → Vrr.CmdsFrom A s s' → Steps A p s' s'' → Steps A p s s''

/-- One model step that sends no PREPARE: it is not a client's request. -/
theorem Steps.one {A : Term → Prop} {p : Vrr.Replica c} {s s₁ : Vrr.Sys c Term} (step : Vrr.Step p s s₁)
    (notPrepare : ∀ v cmd n k, s₁.msgs ≠ s.msgs ++ [.prepare v cmd n k]) : Steps A p s s₁ :=
  .step step (Vrr.CmdsKept.of_msgs step notPrepare).from .refl

/-- The code names replica `q` by `ids q`, its node ids tell replicas apart
as `==` does, its set of the others lists every other replica, and from its
node id and that set it computes the primary of every view as the model does. -/
structure Named (d : Dispatcher) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r : Term) : Prop where
  self : Bound "node_id" r (ids p)
  distinct : ∀ q q', Erlang.erlang.«==/2» (ids q) (ids q') = .ok (boolTerm (decide (q = q')))
  exact : ∀ q q', Erlang.erlang.«=:=/2» (ids q) (ids q') = .ok (boolTerm (decide (q = q')))
  size : Bound "cluster_size" r (.integer c.n)
  others : ∃ R, Bound "replicas" r R ∧ (∀ v : Nat,
    (do
      let l ← Elixir.MapSet.«to_list/1» d R
      Elixir.Vsr.Configuration.«primary/2» d (.cons (ids p) l) (.integer v)) =
      .ok (ids (Vrr.primary c v))) ∧
    ∃ l, Elixir.MapSet.«to_list/1» d R = .ok (Term.list l) ∧ ∀ q, q ≠ p → ids q ∈ l

theorem Named.put {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {E : List (Term × Term)} {k : String} (y : Term) (named : Named d ids p (.map E))
    (node : k ≠ "node_id" := by decide) (replicas : k ≠ "replicas" := by decide)
    (size : k ≠ "cluster_size" := by decide) :
    Named d ids p (.map (Term.mapPut (.atom k) y E)) := by
  obtain ⟨R, bound, primary, members⟩ := named.others
  exact ⟨named.self.put node, named.distinct, named.exact, named.size.put size, R, bound.put replicas, primary,
    members⟩

open Elixir.Vsr.Replica in
theorem Named.primary_for_view {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) (v : Nat) :
    «primary_for_view/2» d (.integer v) r = .ok (ids (Vrr.primary c v)) := by
  obtain ⟨R, bound, primary, -⟩ := named.others
  unfold «primary_for_view/2»
  simp only [named.self, bound, Except.pure_eq_ok, Except.ok_bind]
  exact primary v

/-- The keys no step changes: what the replica is, and whom it replicates
with. -/
def fixedKeys : List String := ["__struct__", "module", "node_id", "cluster_size", "replicas"]

/-- `v` binds the fixed keys as `r₀` does. -/
def FixedKeys (r₀ v : Term) : Prop := ∀ k ∈ fixedKeys, ∀ x, Bound k r₀ x → Bound k v x

theorem FixedKeys.refl (r : Term) : FixedKeys r r := fun _ _ _ h => h

/-- The elements of a proper list. -/
def termList : Term → Option (List Term)
  | .nil => some []
  | .cons h t => (termList t).map (h :: ·)
  | _ => none

@[simp] theorem termList_list : ∀ l : List Term, termList (Term.list l) = some l
  | [] => rfl
  | h :: t => by simp [termList, termList_list t]

/-- The log that the write `W` of a `{:persist, durable, W}` effect leaves of
the log `l`, as `persist/4` of `Vsr.LawKv` writes it: `nil` leaves it,
`{:append, es}` appends `es`, `{:replace, es}` replaces it. -/
def writeLog (W : Term) (l : List Term) : Option (List Term) :=
  match W with
  | .atom "nil" => some l
  | .tuple ⟨[.atom "append", es]⟩ => (termList es).map (l ++ ·)
  | .tuple ⟨[.atom "replace", es]⟩ => termList es
  | _ => none

/-- `v`'s pending log write takes the log of `r₀`, which began the step with
none pending, to `v`'s log. -/
def Written (r₀ v : Term) : Prop :=
  ∀ L₀, Bound "log" r₀ (Term.list L₀) → Bound "log_write" r₀ (.atom "nil") →
    ∃ W L, Bound "log_write" v W ∧ Bound "log" v (Term.list L) ∧ writeLog W L₀ = some L

theorem FixedKeys.put {r₀ : Term} {E : List (Term × Term)} {k : String} (y : Term)
    (fixed : FixedKeys r₀ (.map E)) (other : k ∉ fixedKeys := by decide) :
    FixedKeys r₀ (.map (Term.mapPut (.atom k) y E)) :=
  fun k' hk x h => (fixed k' hk x h).put fun same => other (same ▸ hk)

/-- What a replica's disk holds: the durable state last written (`nil` before
the first write) and the log. -/
structure Disk where
  durable : Term
  log : List Term

/-- The disk after the effect `x`: a `{:persist, durable, W}` writes the
durable state and the log write `W` in one write; other effects leave it. -/
def Disk.apply (k : Disk) (x : Term) : Disk :=
  match x with
  | .tuple ⟨[.atom "persist", D, W]⟩ =>
    match writeLog W k.log with
    | some l => ⟨D, l⟩
    | none => k
  | _ => k

/-- The disk after the effects `E`, in order. -/
def Disk.write (k : Disk) (E : List Term) : Disk := E.foldl Disk.apply k

/-- The durable state of `r` is as a replica begins (§4). -/
def Initial (r : Term) : Prop :=
  Bound "view_number" r (.integer 0) ∧ Bound "status" r (.atom "normal") ∧
    Bound "last_normal_view" r (.integer 0) ∧ Bound "commit_number" r (.integer 0) ∧
    Bound "do_view_change_sent" r (.atom "false")

/-- The disk `k` holds the replica `r`: its log, and its durable state, which
the disk lacks only before the first write, while `r` is as it began. -/
def DiskOf (r : Term) (k : Disk) : Prop :=
  Bound "log" r (Term.list k.log) ∧
    ((k.durable = .atom "nil" ∧ k.log = [] ∧ Initial r) ∨
      ∃ D, k.durable = .map D ∧ ∀ key ∈ durableKeys, ∀ x, Bound key r x → Bound key (.map D) x)

/-- A step from `r` to `r'` with the effects `effs` keeps a disk that held `r`
holding the replica: all of them leave it holding `r'`, and so does every
part of them but none, the step's one write coming first (§8). -/
def DiskStep (r r' effs : Term) : Prop :=
  ∃ E, effs = Term.list E ∧ ∀ k, DiskOf r k →
    DiskOf r' (k.write E) ∧ ∀ i, 0 < i → k.write (E.take i) = k.write E

theorem FixedKeys.keep {r₀ v v' : Term} {ks : List String} (fixed : FixedKeys r₀ v) (keeps : Keeps ks v v')
    (apart : ∀ k ∈ fixedKeys, k ∉ ks := by decide) : FixedKeys r₀ v' :=
  fun k hk x h => keeps k (apart k hk) x (fixed k hk x h)

theorem Written.keep {r₀ v v' : Term} {ks : List String} (written : Written r₀ v) (keeps : Keeps ks v v')
    (apart : "log" ∉ ks ∧ "log_write" ∉ ks := by decide) : Written r₀ v' := fun L₀ log write => by
  obtain ⟨W, L, hw, hl, eq⟩ := written L₀ log write
  exact ⟨W, L, keeps _ apart.2 _ hw, keeps _ apart.1 _ hl, eq⟩

theorem termList_eq : ∀ {t : Term} {l : List Term}, termList t = some l → t = Term.list l
  | .nil, l, h => by simp only [termList, Option.some.injEq] at h; subst h; rfl
  | .cons x t, l, h => by
    simp only [termList, Option.map_eq_some_iff] at h
    obtain ⟨l', h', rfl⟩ := h
    rw [termList_eq h']
  | .integer _, _, h | .float _, _, h | .atom _, _, h | .reference _, _, h | .function .., _, h
  | .pid _, _, h | .tuple _, _, h | .map _, _, h | .bitstring .., _, h => by simp [termList] at h

/-- The keys only `Fixed.append` and `Fixed.replace` change, besides the
fixed keys no handler changes. -/
def heldKeys : List String := fixedKeys ++ ["log", "log_write"]

/-- What a handler keeps of the replica `r₀` it began with: the fixed keys,
and a log write that takes `r₀`'s log to its own. -/
def Fixed (r₀ v : Term) : Prop := FixedKeys r₀ v ∧ Written r₀ v

theorem Fixed.refl (r : Term) : Fixed r r :=
  ⟨FixedKeys.refl r, fun L₀ log write => ⟨_, L₀, write, log, by simp [writeLog]⟩⟩

theorem Fixed.put {r₀ : Term} {E : List (Term × Term)} {k : String} (y : Term) (fixed : Fixed r₀ (.map E))
    (other : k ∉ heldKeys := by decide) : Fixed r₀ (.map (Term.mapPut (.atom k) y E)) := by
  refine ⟨fun k' hk x h => (fixed.1 k' hk x h).put fun same => other (same ▸ by simp [heldKeys, hk]),
    fun L₀ log write => ?_⟩
  obtain ⟨W, L, hw, hl, eq⟩ := fixed.2 L₀ log write
  exact ⟨W, L, hw.put fun same => other (same ▸ by simp [heldKeys]),
    hl.put fun same => other (same ▸ by simp [heldKeys]), eq⟩

/-- `replace_log/2`: the log write replaces the log with the new one. -/
theorem Fixed.replace {r₀ : Term} {E : List (Term × Term)} (l : List Term) (fixed : FixedKeys r₀ (.map E)) :
    Fixed r₀ (.map (Term.mapPut (.atom "log_write") (.tuple #[.atom "replace", Term.list l])
      (Term.mapPut (.atom "log") (Term.list l) E))) :=
  ⟨(fixed.put _).put _, fun _ _ _ => ⟨_, l, Bound.put_same, Bound.put_same.put (by decide), by simp [writeLog]⟩⟩

theorem Fixed.keep {r₀ v v' : Term} {ks : List String} (fixed : Fixed r₀ v) (keeps : Keeps ks v v')
    (apart : ∀ k ∈ heldKeys, k ∉ ks := by decide) : Fixed r₀ v' := by
  refine ⟨fun k hk x h => keeps k (apart k (by simp [heldKeys, hk])) x (fixed.1 k hk x h),
    fun L₀ log write => ?_⟩
  obtain ⟨W, L, hw, hl, eq⟩ := fixed.2 L₀ log write
  exact ⟨W, L, keeps _ (apart _ (by simp [heldKeys])) _ hw, keeps _ (apart _ (by simp [heldKeys])) _ hl, eq⟩

/-- A replica that binds the fixed keys as `r` does names the others as `r`
does. -/
theorem Named.of_fixed {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r r' : Term}
    (named : Named d ids p r) (fixed : FixedKeys r r') : Named d ids p r' := by
  obtain ⟨R, bound, primary, members⟩ := named.others
  exact ⟨fixed _ (by simp [fixedKeys]) _ named.self, named.distinct, named.exact,
    fixed _ (by simp [fixedKeys]) _ named.size, R, fixed _ (by simp [fixedKeys]) _ bound, primary, members⟩

/-- The step of `r` on the event `e`, returning `r'` and the effects `effs`,
refines the model: from any system with `p` in a state of `r` and the
messages `known` in its network, model steps of `p` reach a state of `r'`
and send every modelled message of `effs`. -/
def Refines (A : Term → Prop) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (known : List (Vrr.Msg Term))
    (r r' effs : Term) : Prop :=
  ∀ s : Vrr.Sys c Term, Abs r (s.procs p) → Mem ids p r s → (∀ M ∈ known, M ∈ s.msgs) →
    ∃ s', Steps A p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs (Vrr.committed (s'.procs p)) ∧ FixedKeys r r' ∧ Bound "effects" r' .nil ∧
      Bound "log_write" r' (.atom "nil") ∧ DiskStep r r' effs

def memKeys : List String := ["start_view_changes", "prepare_oks", "do_view_changes"]

theorem Mem.put {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {E : List (Term × Term)}
    {s : Vrr.Sys c Term} {k : String} (y : Term) (mem : Mem ids p (.map E) s) (other : k ∉ memKeys := by decide) :
    Mem ids p (.map (Term.mapPut (.atom k) y E)) s := by
  simp only [memKeys, List.mem_cons, List.not_mem_nil, or_false, not_or] at other
  obtain ⟨⟨Q, svcs, nodup, sent⟩, ⟨O, oks, acked⟩, ⟨D, dvcs, held⟩⟩ := mem
  exact ⟨⟨Q, svcs.put other.1, nodup, sent⟩, ⟨O, oks.put other.2.1, acked⟩, ⟨D, dvcs.put other.2.2, held⟩⟩

/-- More messages, in the same view. -/
theorem Mem.mono {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term} {s s' : Vrr.Sys c Term}
    (mem : Mem ids p r s) (view : (s'.procs p).viewNum = (s.procs p).viewNum)
    (grow : ∀ M ∈ s.msgs, M ∈ s'.msgs) : Mem ids p r s' := by
  obtain ⟨⟨Q, svcs, nodup, sent⟩, ⟨O, oks, acked⟩, ⟨D, dvcs, held⟩⟩ := mem
  refine ⟨⟨Q, svcs, nodup, fun q h => ?_⟩, ⟨O, oks, fun kv h => ?_⟩, ⟨D, dvcs, fun kv h => ?_⟩⟩
  · obtain ⟨ne, m⟩ := sent q h; exact ⟨ne, view ▸ grow _ m⟩
  · obtain ⟨q, n, eq, ne, m⟩ := acked kv h; exact ⟨q, n, eq, ne, view ▸ grow _ m⟩
  · obtain ⟨q, log, lnv, k, eq, abs, m⟩ := held kv h; exact ⟨q, log, lnv, k, eq, view ▸ abs, view ▸ grow _ m⟩

theorem Mem.keep {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r r' : Term} {s : Vrr.Sys c Term}
    {ks : List String} (mem : Mem ids p r s) (keeps : Keeps ks r r') (other : ∀ k ∈ memKeys, k ∉ ks := by decide) :
    Mem ids p r' s := by
  obtain ⟨⟨Q, svcs, nodup, sent⟩, ⟨O, oks, acked⟩, ⟨D, dvcs, held⟩⟩ := mem
  exact ⟨⟨Q, keeps _ (other _ (by simp [memKeys])) _ svcs, nodup, sent⟩,
    ⟨O, keeps _ (other _ (by simp [memKeys])) _ oks, acked⟩, ⟨D, keeps _ (other _ (by simp [memKeys])) _ dvcs, held⟩⟩

/-- Nothing remembered. -/
theorem Mem.empty {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term} (s : Vrr.Sys c Term)
    (svcs : Bound "start_view_changes" r .nil) (oks : Bound "prepare_oks" r (.map []))
    (dvcs : Bound "do_view_changes" r (.map [])) : Mem ids p r s :=
  ⟨⟨[], svcs, List.nodup_nil, by simp⟩, ⟨[], oks, by simp⟩, ⟨[], dvcs, by simp⟩⟩

def absKeys : List String :=
  ["view_number", "status", "log", "commit_number", "last_normal_view", "do_view_change_sent", "client_table",
    "op_number", "inner"]

theorem Abs.put {E : List (Term × Term)} {ps : Vrr.ProcState Term} {k : String} (y : Term)
    (abs : Abs (.map E) ps) (other : k ∉ absKeys := by decide) :
    Abs (.map (Term.mapPut (.atom k) y E)) ps := by
  simp only [absKeys, List.mem_cons, List.not_mem_nil, or_false, not_or] at other
  obtain ⟨L, log, logAbs⟩ := abs.log
  obtain ⟨T, L', table, log', ok⟩ := abs.table
  obtain ⟨T₂, I, table₂, inner, exec, answers⟩ := abs.exec
  exact ⟨abs.view.put other.1, abs.status.put other.2.1, abs.live,
    ⟨L, log.put other.2.2.1, logAbs⟩, abs.commit.put other.2.2.2.1,
    abs.lnv.put other.2.2.2.2.1, abs.dvc.put other.2.2.2.2.2.1,
    abs.op.put other.2.2.2.2.2.2.2.1, ⟨T, L', table.put other.2.2.2.2.2.2.1, log'.put other.2.2.1, ok⟩,
    ⟨T₂, I, table₂.put other.2.2.2.2.2.2.1, inner.put other.2.2.2.2.2.2.2.2, exec, answers⟩⟩

/-- Putting a key other than the client table and the log keeps the table's
agreement with the log. -/
theorem Abs.table_put {E : List (Term × Term)} {ps : Vrr.ProcState Term} {k : String} (y : Term)
    (abs : Abs (.map E) ps) (other : k ≠ "client_table" ∧ k ≠ "log" := by decide) :
    ∃ T L, Bound "client_table" (.map (Term.mapPut (.atom k) y E)) (.map T) ∧
      Bound "log" (.map (Term.mapPut (.atom k) y E)) (Term.list L) ∧ TableOk T L := by
  obtain ⟨T, L, table, log, ok⟩ := abs.table
  exact ⟨T, L, table.put other.1, log.put other.2, ok⟩

/-- An effect that is neither a send nor a write to disk: a handler's
effects hold no write, which `step/2` alone adds (§8). -/
def NotSend (x : Term) : Prop :=
  (∀ to m, x ≠ .tuple #[.atom "send", to, m]) ∧ (∀ D W, x ≠ .tuple #[.atom "persist", D, W]) ∧
    ∀ client m, x = .tuple #[.atom "reply", client, m] → ¬ Bound "__struct__" m (.atom "Elixir.Vsr.Message.Reply")

/-- The REPLY `m` to `client` answers its request at its place in the
committed commands `C`. -/
def Answers (client m : Term) (C : List Term) : Prop :=
  ∃ q x, Bound "request_number" m q ∧ Bound "result" m x ∧ Answer client q x C

/-- Every modelled message the effects `L` send is in the network `msgs`,
none of them writes to disk, and every REPLY among them answers its request
at its place in the committed commands `C`. -/
def SendsOk (ids : Vrr.Replica c → Term) (L : List Term) (msgs : List (Vrr.Msg Term)) (C : List Term) : Prop :=
  (∀ to m, Term.tuple #[.atom "send", to, m] ∈ L →
    ∀ tag ∈ modelled, Bound "__struct__" m (.atom tag) → ∃ M, MsgAbs ids to m M ∧ M ∈ msgs) ∧
  (∀ D W, Term.tuple #[.atom "persist", D, W] ∉ L) ∧
  ∀ client m, Term.tuple #[.atom "reply", client, m] ∈ L →
    Bound "__struct__" m (.atom "Elixir.Vsr.Message.Reply") → Answers client m C

theorem SendsOk.nil (ids : Vrr.Replica c → Term) (msgs : List (Vrr.Msg Term)) (C : List Term) :
    SendsOk ids [] msgs C :=
  ⟨fun _ _ h => by simp at h, fun _ _ h => by simp at h, fun _ _ h => by simp at h⟩

theorem Exec.append : ∀ {I I' I'' : Term} {A B : List Term}, Exec I A I' → Exec I' B I'' → Exec I (A ++ B) I''
  | _, _, _, [], _, .nil _, b => b
  | _, _, _, _ :: _, _, .cons step rest, b => .cons step (rest.append b)

theorem Exec.split : ∀ {I I'' : Term} {A B : List Term}, Exec I (A ++ B) I'' → ∃ I', Exec I A I' ∧ Exec I' B I''
  | _, _, [], _, e => ⟨_, .nil _, e⟩
  | _, _, _ :: _, _, .cons step rest => by
    obtain ⟨I', a, b⟩ := Exec.split rest
    exact ⟨I', .cons step a, b⟩

theorem Exec.unique : ∀ {I I' I'' : Term} {A : List Term}, Exec I A I' → Exec I A I'' → I' = I''
  | _, _, _, [], .nil _, .nil _ => rfl
  | _, _, _, _ :: _, .cons step rest, .cons step' rest' => by
    rw [step] at step'
    simp only [Except.ok.injEq, Term.tuple.injEq, Array.mk.injEq, List.cons.injEq, and_true] at step'
    obtain ⟨rfl, -⟩ := step'
    exact Exec.unique rest rest'

theorem Answer.mono {client q x : Term} {C C' : List Term} (answer : Answer client q x C) (grow : C <+: C') :
    Answer client q x C' := by
  obtain ⟨i, client', op, I, I', at_i, same, exec, step⟩ := answer
  obtain ⟨D, rfl⟩ := grow
  have lt : i < C.length := by
    rcases Nat.lt_or_ge i C.length with h | h
    · exact h
    · rw [List.getElem?_eq_none h] at at_i
      cases at_i
  refine ⟨i, client', op, I, I', ?_, same, ?_, step⟩
  · rw [List.getElem?_append_left lt]; exact at_i
  · rw [List.take_append_of_le_length (by omega)]; exact exec

theorem Answers.mono {client m : Term} {C C' : List Term} (answers : Answers client m C) (grow : C <+: C') :
    Answers client m C' := by
  obtain ⟨q, x, hq, hx, answer⟩ := answers
  exact ⟨q, x, hq, hx, answer.mono grow⟩

theorem SendsOk.mono {ids : Vrr.Replica c → Term} {L : List Term} {msgs msgs' : List (Vrr.Msg Term)}
    {C C' : List Term} (ok : SendsOk ids L msgs C) (grow : ∀ M ∈ msgs, M ∈ msgs')
    (longer : C <+: C' := by exact List.prefix_refl _) : SendsOk ids L msgs' C' :=
  ⟨fun to m h tag tagged bound => by
    obtain ⟨M, abs, mem⟩ := ok.1 to m h tag tagged bound
    exact ⟨M, abs, grow M mem⟩, ok.2.1, fun client m h struct => (ok.2.2 client m h struct).mono longer⟩

/-- An effect other than a send, a write or a REPLY. -/
theorem SendsOk.other {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} {C : List Term}
    {x : Term} (ok : SendsOk ids L msgs C) (notSend : NotSend x) :
    SendsOk ids (x :: L) msgs C :=
  ⟨fun to m h => by
    rcases List.mem_cons.mp h with h | h
    · exact absurd h.symm (notSend.1 to m)
    · exact ok.1 to m h,
   fun D W h => by
    rcases List.mem_cons.mp h with h | h
    · exact notSend.2.1 D W h.symm
    · exact ok.2.1 D W h,
   fun client m h struct => by
    rcases List.mem_cons.mp h with h | h
    · exact absurd struct (notSend.2.2 client m h.symm)
    · exact ok.2.2 client m h struct⟩

/-- A send of a message the network holds. -/
theorem SendsOk.send {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} {C : List Term}
    {to m : Term} {M : Vrr.Msg Term} (ok : SendsOk ids L msgs C) (abs : MsgAbs ids to m M) (mem : M ∈ msgs) :
    SendsOk ids (.tuple #[.atom "send", to, m] :: L) msgs C :=
  ⟨fun to' m' h tag tagged bound => by
    rcases List.mem_cons.mp h with h | h
    · simp only [Term.tuple.injEq, List.cons.injEq, Array.mk.injEq, true_and, and_true] at h
      obtain ⟨rfl, rfl⟩ := h
      exact ⟨M, abs, mem⟩
    · exact ok.1 to' m' h tag tagged bound,
   fun D W h => by
    rcases List.mem_cons.mp h with h | h
    · simp at h
    · exact ok.2.1 D W h,
   fun client m' h struct => by
    rcases List.mem_cons.mp h with h | h
    · simp at h
    · exact ok.2.2 client m' h struct⟩

/-- A REPLY that answers its request. -/
theorem SendsOk.reply {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} {C : List Term}
    {client m : Term} (ok : SendsOk ids L msgs C) (answers : Answers client m C) :
    SendsOk ids (.tuple #[.atom "reply", client, m] :: L) msgs C :=
  ⟨fun to m' h => by
    rcases List.mem_cons.mp h with h | h
    · simp at h
    · exact ok.1 to m' h,
   fun D W h => by
    rcases List.mem_cons.mp h with h | h
    · simp at h
    · exact ok.2.1 D W h,
   fun client' m' h struct => by
    rcases List.mem_cons.mp h with h | h
    · simp only [Term.tuple.injEq, List.cons.injEq, Array.mk.injEq, true_and, and_true] at h
      obtain ⟨rfl, rfl⟩ := h
      exact answers
    · exact ok.2.2 client' m' h struct⟩

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
