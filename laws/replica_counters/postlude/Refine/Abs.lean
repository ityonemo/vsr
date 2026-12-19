module

public import Counters.Restore
public import Vrr.Model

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

/-- The client table `T` of the log `L` (§4, §6.5 of SPECIFICATION.md): each
client's record is its latest request number and either `:pending` or the
result of executing it, and covers every request of the client in the log. -/
def TableOk (T : List (Term × Term)) (L : List Term) : Prop :=
  (∀ key v, Term.mapLookup T key = some v → ∃ rec res : Term, v = .tuple #[rec, res] ∧
    (res = .atom "pending" ∨ ∃ x, res = .tuple #[.atom "executed", x])) ∧
  (∀ e ∈ L, ∃ client q rec res : Term, Bound "client_id" e client ∧ Bound "request_number" e q ∧
    Term.mapLookup T client = some (.tuple #[rec, res]) ∧ Erlang.erlang.«=</2» q rec = .ok Term.true)

/-- The replica term `r` is in the model state `ps`. `last_normal_view` and
`do_view_change_sent` matter only in view change, where the model reads
`lastNormalView` and `dvcSent`; the model's
`nonce` belongs to the paper's recovery, which the code replaces (§8). -/
structure Abs (r : Term) (ps : Vrr.ProcState Term) : Prop where
  view : Bound "view_number" r (.integer ps.viewNum)
  status : Bound "status" r (statusTerm ps.status)
  live : ps.status ≠ .recovering
  log : ∃ L, Bound "log" r (Term.list L) ∧ LogAbs 1 L ps.log
  commit : Bound "commit_number" r (.integer ps.commitNum)
  lnv : ps.status = .viewChange → Bound "last_normal_view" r (.integer ps.lastNormalView)
  dvc : ps.status = .viewChange → Bound "do_view_change_sent" r (boolTerm ps.dvcSent)
  /-- Not of the model: the op-number is the log's length. -/
  op : Bound "op_number" r (.integer ps.log.length)
  /-- Not of the model: the client table agrees with the log (§6.5). -/
  table : ∃ T L, Bound "client_table" r (.map T) ∧ Bound "log" r (Term.list L) ∧ TableOk T L

variable {c : Vrr.Config}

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
def Sent (ids : Vrr.Replica c → Term) (effs : Term) (msgs : List (Vrr.Msg Term)) : Prop :=
  ∃ E, effs = Term.list E ∧ ∀ to m, Term.tuple #[.atom "send", to, m] ∈ E →
    ∀ tag ∈ modelled, Bound "__struct__" m (.atom tag) → ∃ M, MsgAbs ids to m M ∧ M ∈ msgs

/-- Some number of model steps of replica `p`. -/
inductive Steps (p : Vrr.Replica c) : Vrr.Sys c Term → Vrr.Sys c Term → Prop where
  | refl {s} : Steps p s s
  | step {s s' s''} : Vrr.Step p s s' → Steps p s' s'' → Steps p s s''

/-- The code names replica `q` by `ids q`, its node ids tell replicas apart
as `==` does, and from its node id and the set of the others it computes the
primary of every view as the model does. -/
structure Named (d : Dispatcher) (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (r : Term) : Prop where
  self : Bound "node_id" r (ids p)
  distinct : ∀ q q', Erlang.erlang.«==/2» (ids q) (ids q') = .ok (boolTerm (decide (q = q')))
  exact : ∀ q q', Erlang.erlang.«=:=/2» (ids q) (ids q') = .ok (boolTerm (decide (q = q')))
  size : Bound "cluster_size" r (.integer c.n)
  others : ∃ R, Bound "replicas" r R ∧ ∀ v : Nat,
    (do
      let l ← Elixir.MapSet.«to_list/1» d R
      Elixir.Vsr.Configuration.«primary/2» d (.cons (ids p) l) (.integer v)) =
      .ok (ids (Vrr.primary c v))

theorem Named.put {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c}
    {E : List (Term × Term)} {k : String} (y : Term) (named : Named d ids p (.map E))
    (node : k ≠ "node_id" := by decide) (replicas : k ≠ "replicas" := by decide)
    (size : k ≠ "cluster_size" := by decide) :
    Named d ids p (.map (Term.mapPut (.atom k) y E)) := by
  obtain ⟨R, bound, primary⟩ := named.others
  exact ⟨named.self.put node, named.distinct, named.exact, named.size.put size, R, bound.put replicas, primary⟩

open Elixir.Vsr.Replica in
theorem Named.primary_for_view {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r : Term}
    (named : Named d ids p r) (v : Nat) :
    «primary_for_view/2» d (.integer v) r = .ok (ids (Vrr.primary c v)) := by
  obtain ⟨R, bound, primary⟩ := named.others
  unfold «primary_for_view/2»
  simp only [named.self, bound, Except.pure_eq_ok, Except.ok_bind]
  exact primary v

/-- The keys no step changes: what the replica is, and whom it replicates
with. -/
def fixedKeys : List String := ["__struct__", "module", "node_id", "cluster_size", "replicas"]

/-- `v` binds the fixed keys as `r₀` does. -/
def Fixed (r₀ v : Term) : Prop := ∀ k ∈ fixedKeys, ∀ x, Bound k r₀ x → Bound k v x

theorem Fixed.refl (r : Term) : Fixed r r := fun _ _ _ h => h

theorem Fixed.put {r₀ : Term} {E : List (Term × Term)} {k : String} (y : Term) (fixed : Fixed r₀ (.map E))
    (other : k ∉ fixedKeys := by decide) : Fixed r₀ (.map (Term.mapPut (.atom k) y E)) :=
  fun k' hk x h => (fixed k' hk x h).put fun same => other (same ▸ hk)

theorem Fixed.keep {r₀ v v' : Term} {ks : List String} (fixed : Fixed r₀ v) (keeps : Keeps ks v v')
    (apart : ∀ k ∈ fixedKeys, k ∉ ks := by decide) : Fixed r₀ v' :=
  fun k hk x h => keeps k (apart k hk) x (fixed k hk x h)

/-- A replica that binds the fixed keys as `r` does names the others as `r`
does. -/
theorem Named.of_fixed {d : Dispatcher} {ids : Vrr.Replica c → Term} {p : Vrr.Replica c} {r r' : Term}
    (named : Named d ids p r) (fixed : Fixed r r') : Named d ids p r' := by
  obtain ⟨R, bound, primary⟩ := named.others
  exact ⟨fixed _ (by simp [fixedKeys]) _ named.self, named.distinct, named.exact,
    fixed _ (by simp [fixedKeys]) _ named.size, R, fixed _ (by simp [fixedKeys]) _ bound, primary⟩

/-- The step of `r` on the event `e`, returning `r'` and the effects `effs`,
refines the model: from any system with `p` in a state of `r` and the
messages `known` in its network, model steps of `p` reach a state of `r'`
and send every modelled message of `effs`. -/
def Refines (ids : Vrr.Replica c → Term) (p : Vrr.Replica c) (known : List (Vrr.Msg Term))
    (r r' effs : Term) : Prop :=
  ∀ s : Vrr.Sys c Term, Abs r (s.procs p) → Mem ids p r s → (∀ M ∈ known, M ∈ s.msgs) →
    ∃ s', Steps p s s' ∧ Abs r' (s'.procs p) ∧ Mem ids p r' s' ∧ Sent ids effs s'.msgs ∧ Fixed r r' ∧ Bound "effects" r' .nil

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
    "op_number"]

theorem Abs.put {E : List (Term × Term)} {ps : Vrr.ProcState Term} {k : String} (y : Term)
    (abs : Abs (.map E) ps) (other : k ∉ absKeys := by decide) :
    Abs (.map (Term.mapPut (.atom k) y E)) ps := by
  simp only [absKeys, List.mem_cons, List.not_mem_nil, or_false, not_or] at other
  obtain ⟨L, log, logAbs⟩ := abs.log
  obtain ⟨T, L', table, log', ok⟩ := abs.table
  exact ⟨abs.view.put other.1, abs.status.put other.2.1, abs.live,
    ⟨L, log.put other.2.2.1, logAbs⟩, abs.commit.put other.2.2.2.1,
    fun vc => (abs.lnv vc).put other.2.2.2.2.1, fun vc => (abs.dvc vc).put other.2.2.2.2.2.1,
    abs.op.put other.2.2.2.2.2.2.2, ⟨T, L', table.put other.2.2.2.2.2.2.1, log'.put other.2.2.1, ok⟩⟩

/-- Putting a key other than the client table and the log keeps the table's
agreement with the log. -/
theorem Abs.table_put {E : List (Term × Term)} {ps : Vrr.ProcState Term} {k : String} (y : Term)
    (abs : Abs (.map E) ps) (other : k ≠ "client_table" ∧ k ≠ "log" := by decide) :
    ∃ T L, Bound "client_table" (.map (Term.mapPut (.atom k) y E)) (.map T) ∧
      Bound "log" (.map (Term.mapPut (.atom k) y E)) (Term.list L) ∧ TableOk T L := by
  obtain ⟨T, L, table, log, ok⟩ := abs.table
  exact ⟨T, L, table.put other.1, log.put other.2, ok⟩

/-- Every modelled message the effects `L` send is in the network `msgs`. -/
def SendsOk (ids : Vrr.Replica c → Term) (L : List Term) (msgs : List (Vrr.Msg Term)) : Prop :=
  ∀ to m, Term.tuple #[.atom "send", to, m] ∈ L →
    ∀ tag ∈ modelled, Bound "__struct__" m (.atom tag) → ∃ M, MsgAbs ids to m M ∧ M ∈ msgs

theorem SendsOk.nil (ids : Vrr.Replica c → Term) (msgs : List (Vrr.Msg Term)) : SendsOk ids [] msgs :=
  fun _ _ h => by simp at h

theorem SendsOk.mono {ids : Vrr.Replica c → Term} {L : List Term} {msgs msgs' : List (Vrr.Msg Term)}
    (ok : SendsOk ids L msgs) (grow : ∀ M ∈ msgs, M ∈ msgs') : SendsOk ids L msgs' :=
  fun to m h tag tagged bound => by
    obtain ⟨M, abs, mem⟩ := ok to m h tag tagged bound
    exact ⟨M, abs, grow M mem⟩

/-- An effect other than a send. -/
theorem SendsOk.other {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)} {x : Term}
    (ok : SendsOk ids L msgs) (notSend : ∀ to m, x ≠ .tuple #[.atom "send", to, m]) :
    SendsOk ids (x :: L) msgs := fun to m h => by
  rcases List.mem_cons.mp h with h | h
  · exact absurd h.symm (notSend to m)
  · exact ok to m h

/-- A send of a message the network holds. -/
theorem SendsOk.send {ids : Vrr.Replica c → Term} {L : List Term} {msgs : List (Vrr.Msg Term)}
    {to m : Term} {M : Vrr.Msg Term} (ok : SendsOk ids L msgs) (abs : MsgAbs ids to m M) (mem : M ∈ msgs) :
    SendsOk ids (.tuple #[.atom "send", to, m] :: L) msgs := fun to' m' h tag tagged bound => by
  rcases List.mem_cons.mp h with h | h
  · simp only [Term.tuple.injEq, List.cons.injEq, Array.mk.injEq, true_and, and_true] at h
    obtain ⟨rfl, rfl⟩ := h
    exact ⟨M, abs, mem⟩
  · exact ok to' m' h tag tagged bound

end Elixir.Vsr.Laws.ReplicaCountersTest.Refine
