module

/-
A model of Viewstamped Replication as `SPECIFICATION.md` describes it: VR
Revisited (Liskov & Cowling, MIT-CSAIL-TR-2012-021, in `papers/`). Section
numbers below are those of `SPECIFICATION.md`.

## Scope

Modelled: normal operation (§5), view change (§6), state transfer (§7) and
recovery (§8), for a group of `n = 2f + 1` replicas (§1).

Not modelled yet: clients, the client table and REPLY (§5.7, §6.5, §8.1).
A request is a value of `Cmd`; the primary accepts a request only if it is
not already in its log, which stands in for the client table's duplicate
check. This allows every behaviour the client table allows, and more, so
safety proved here holds with it. Reconfiguration and the optimizations of
the paper are out of scope, as in `SPECIFICATION.md`.

## How the system model is represented

* The network is the set of all messages ever sent, a list that only grows.
  A step may take any message in it, any number of times, in any order: this
  covers delay, reordering and duplication. A message a replica never takes
  is lost.
* A step is one replica handling one event: a timer, a message, or a crash
  and restart (§8).
* Timers (§5.6, §6.1) may fire at any time, except that a primary does not
  time out on itself.
* In the paper's diskless recovery, the nonce is a counter kept on disk
  across crashes, as VRR §4.3 allows.
* `op_number` is the length of `log` (I1).
* The bookkeeping sets of §3 are computed from the messages received, as
  sets of distinct replicas.

## Correction for §8: durable state

VR Revisited §4.3 recovers a crashed replica without disk, from the other
replicas. That loses committed operations: the messages a replica sent before
it crashed stay in the network and still count, but the replica forgets them
(`Vrr/Counterexample.lean`). As `SPECIFICATION.md` §8 now says, a replica
writes its state to disk before it sends anything, and restarts from disk.
Both crash rules are here: `restart` is the corrected one, and
`crashDiskless` with `answerRecovery` and `recover` is the paper's, used only
by `NextPaper`. `restart` takes the write to disk to be atomic: a replica
writes its log and the rest of its state at once. `tornRestart`, used only
by `NextTorn`, drops that, and two PREPAREs for the same op-number of the
same view follow (`Vrr/TornWrite.lean`).

## Refinement for §7 case 2

VR Revisited §5.2 has a replica that hears of a later view cut its log back
to its commit-number before it asks for the new state. If its log still
counts in a view change meanwhile, with its old last-normal view, the cut
can lose a committed operation. So it moves to the later view with status
`view-change`, keeps its log until the NEW-STATE arrives, and replaces
everything after its commit-number then.

## Correction for §7: acknowledging a NEW-STATE

In VR Revisited a replica that installs a NEW-STATE sends nothing. With only
`f + 1` replicas up, the primary then waits forever for that backup's
PREPARE-OK on the operations it received. So, as `SPECIFICATION.md` §7 now
says, it sends PREPARE-OK for its new op-number, as after START-VIEW (§6.4).
`Vrr/Temporal.lean` uses this.
-/

public import Vrr.Basic

@[expose] public section

namespace Vrr


/-- A group of `2f + 1` replicas (§1). -/
structure Config where
  f : Nat

def Config.n (c : Config) : Nat := 2 * c.f + 1

theorem Config.n_pos (c : Config) : 0 < c.n := by
  unfold Config.n
  omega

/-- Replica numbers, the indices into the configuration (§2). -/
abbrev Replica (c : Config) := Fin c.n

/-- `primary(v) = configuration[v mod n]` (§2). -/
def primary (c : Config) (v : Nat) : Replica c :=
  ⟨v % c.n, Nat.mod_lt _ c.n_pos⟩

inductive Status where
  | normal
  | viewChange
  | recovering
  deriving DecidableEq, Repr

/-- Replica state (§3). -/
structure ProcState (Cmd : Type) where
  viewNum : Nat
  status : Status
  log : List Cmd
  commitNum : Nat
  lastNormalView : Nat
  /-- DO-VIEW-CHANGE is sent once per view (§6.2). -/
  dvcSent : Bool
  /-- The nonce of the latest RECOVERY (§8). -/
  nonce : Nat
  deriving DecidableEq, Repr

/-- Messages (§4). REQUEST and REPLY are not modelled. -/
inductive Msg (Cmd : Type) where
  /-- PREPARE `v, m, n, k`. -/
  | prepare (v : Nat) (cmd : Cmd) (n k : Nat)
  /-- PREPARE-OK `v, n, i`. -/
  | prepareOk (v n i : Nat)
  /-- COMMIT `v, k`. -/
  | commit (v k : Nat)
  /-- START-VIEW-CHANGE `v, i`. -/
  | startViewChange (v i : Nat)
  /-- DO-VIEW-CHANGE `v, l, v', n, k, i`; `n` is the length of `l`. -/
  | doViewChange (v : Nat) (log : List Cmd) (lastNormalView k i : Nat)
  /-- START-VIEW `v, l, n, k`; `n` is the length of `l`. -/
  | startView (v : Nat) (log : List Cmd) (k : Nat)
  /-- GET-STATE `v, n', i`. -/
  | getState (v n' i : Nat)
  /-- NEW-STATE `v, l, n, k`, to replica `to`. -/
  | newState (v : Nat) (suffix : List Cmd) (n k to : Nat)
  /-- RECOVERY `i, x`. -/
  | recovery (i x : Nat)
  /-- RECOVERY-RESPONSE `v, x, l, n, k, j`, to replica `to`; `l, k` only from a primary. -/
  | recoveryResponse (v x : Nat) (state : Option (List Cmd × Nat)) (j to : Nat)
  deriving DecidableEq, Repr

/-- The replicas and the network. -/
structure Sys (c : Config) (Cmd : Type) where
  procs : Replica c → ProcState Cmd
  msgs : List (Msg Cmd)

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Bookkeeping (§3) -/

def replicas (c : Config) : List (Replica c) := List.finRange c.n

/-- The sender of a PREPARE-OK for view `v` covering op `k`, other than `p` (§5.4). -/
def ackFrom (v k p : Nat) : Msg Cmd → Option Nat
  | .prepareOk v' n q => if v' = v ∧ k ≤ n ∧ q ≠ p then some q else none
  | _ => none

/-- The backups known to have prepared op `k` of view `v`, when `p` is the primary. -/
def ackers (s : Sys c Cmd) (v k p : Nat) : List Nat := s.msgs.filterMap (ackFrom v k p)

/-- The sender of a START-VIEW-CHANGE for view `v`, other than `p` (§6.2). -/
def svcFrom (v p : Nat) : Msg Cmd → Option Nat
  | .startViewChange v' j => if v' = v ∧ j ≠ p then some j else none
  | _ => none

def isDoViewChangeFor (v : Nat) : Msg Cmd → Bool
  | .doViewChange v' _ _ _ _ => v' == v
  | _ => false

def dvcSender : Msg Cmd → Nat
  | .doViewChange _ _ _ _ i => i
  | _ => 0

def dvcCommit : Msg Cmd → Nat
  | .doViewChange _ _ _ k _ => k
  | _ => 0

/-- The view of a PREPARE, PREPARE-OK or COMMIT (§5.1). -/
def normalMsgView : Msg Cmd → Option Nat
  | .prepare v _ _ _ => some v
  | .prepareOk v _ _ => some v
  | .commit v _ => some v
  | _ => none

/-- The sender and view of a RECOVERY-RESPONSE to `p` with nonce `x`. -/
def recoveryFrom (p x : Nat) : Msg Cmd → Option (Nat × Nat)
  | .recoveryResponse v x' _ j to => if to = p ∧ x' = x then some (j, v) else none
  | _ => none

def isPrimary (s : Sys c Cmd) (p : Replica c) : Prop := primary c (s.procs p).viewNum = p

/-! ## Normal operation (§5) -/

section actions

variable (p : Replica c) (s s' : Sys c Cmd)

/-- §5.2: the primary accepts a request and sends PREPARE. -/
def clientRequest : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧ isPrimary s p ∧
    ∃ cmd : Cmd, cmd ∉ ps.log ∧
      s'.procs = update s.procs p { ps with log := ps.log ++ [cmd] } ∧
      s'.msgs = s.msgs ++ [.prepare ps.viewNum cmd (ps.log.length + 1) ps.commitNum]

/-- §5.6: the primary sends COMMIT, which is also its heartbeat. -/
def sendCommit : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧ isPrimary s p ∧
    s'.procs = s.procs ∧ s'.msgs = s.msgs ++ [.commit ps.viewNum ps.commitNum]

/-- §5.4: with `f` backups' PREPARE-OKs covering op `k`, the primary commits up to `k`. -/
def commitOps : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧ isPrimary s p ∧
    ∃ k, ps.commitNum < k ∧ k ≤ ps.log.length ∧
      card (ackers s ps.viewNum k p.val) ≥ c.f ∧
      s'.procs = update s.procs p { ps with commitNum := k } ∧
      s'.msgs = s.msgs

/-- §5.3: a backup accepts the next PREPARE of its view, then applies its commit-number. -/
def acceptPrepare : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧ ¬ isPrimary s p ∧
    ∃ cmd n k, .prepare ps.viewNum cmd n k ∈ s.msgs ∧ n = ps.log.length + 1 ∧
      s'.procs = update s.procs p
        { ps with log := ps.log ++ [cmd], commitNum := max ps.commitNum k } ∧
      s'.msgs = s.msgs ++ [.prepareOk ps.viewNum n p.val]

/-- §5.5: a backup applies a COMMIT for entries it has. -/
def acceptCommit : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧ ¬ isPrimary s p ∧
    ∃ k, .commit ps.viewNum k ∈ s.msgs ∧ ps.commitNum < k ∧ k ≤ ps.log.length ∧
      s'.procs = update s.procs p { ps with commitNum := k } ∧
      s'.msgs = s.msgs

/-! ## View change (§6) -/

/-- §6.1: start a view change to view `w`. -/
def startViewChange (w : Nat) : Prop :=
  let ps := s.procs p
  ps.status ≠ .recovering ∧ ps.viewNum < w ∧
    s'.procs = update s.procs p
      { ps with
        viewNum := w
        status := .viewChange
        lastNormalView := if ps.status = .normal then ps.viewNum else ps.lastNormalView
        dvcSent := false } ∧
    s'.msgs = s.msgs ++ [.startViewChange w p.val]

/-- §6.1, §6.6: the timer expires. A primary does not time out on itself. -/
def timeout : Prop :=
  ¬ ((s.procs p).status = .normal ∧ isPrimary s p) ∧
    startViewChange p s s' ((s.procs p).viewNum + 1)

/-- §6.1, §6.2, §6.3: a START-VIEW-CHANGE or DO-VIEW-CHANGE for a later view. -/
def higherViewChange : Prop :=
  ∃ w, ((∃ j, Msg.startViewChange w j ∈ s.msgs) ∨
      (∃ log lnv k j, Msg.doViewChange w log lnv k j ∈ s.msgs)) ∧
    startViewChange p s s' w

/-- §6.2: with START-VIEW-CHANGEs from `f` others, send DO-VIEW-CHANGE once. -/
def sendDoViewChange : Prop :=
  let ps := s.procs p
  ps.status = .viewChange ∧ ps.dvcSent = false ∧
    card (s.msgs.filterMap (svcFrom ps.viewNum p.val)) ≥ c.f ∧
    s'.procs = update s.procs p { ps with dvcSent := true } ∧
    s'.msgs = s.msgs ++ [.doViewChange ps.viewNum ps.log ps.lastNormalView ps.commitNum p.val]

/--
§6.3: the new primary, with DO-VIEW-CHANGEs from `f + 1` different replicas
including itself, starts the view from the log with the largest
last-normal view, then the largest op-number, and the largest commit-number.
-/
def startView : Prop :=
  let ps := s.procs p
  let w := ps.viewNum
  ps.status = .viewChange ∧ primary c w = p ∧
    ∃ Q : List (Msg Cmd),
      (∀ m ∈ Q, m ∈ s.msgs ∧ isDoViewChangeFor w m = true) ∧
      (Q.map dvcSender).Nodup ∧ c.f + 1 ≤ Q.length ∧ p.val ∈ Q.map dvcSender ∧
      ∃ log lnv k j, Msg.doViewChange w log lnv k j ∈ Q ∧
        (∀ log₂ lnv₂ k₂ j₂, Msg.doViewChange w log₂ lnv₂ k₂ j₂ ∈ Q →
          lnv₂ < lnv ∨ (lnv₂ = lnv ∧ log₂.length ≤ log.length)) ∧
        s'.procs = update s.procs p
          { ps with
            status := .normal
            log := log
            commitNum := (Q.map dvcCommit).foldl max 0
            lastNormalView := w } ∧
        s'.msgs = s.msgs ++ [.startView w log ((Q.map dvcCommit).foldl max 0)]

/-- §6.4: another replica installs a START-VIEW. -/
def acceptStartView : Prop :=
  let ps := s.procs p
  ps.status ≠ .recovering ∧
    ∃ w log k, Msg.startView w log k ∈ s.msgs ∧ primary c w ≠ p ∧
      (ps.viewNum < w ∨ (ps.viewNum = w ∧ ps.status = .viewChange)) ∧
      s'.procs = update s.procs p
        { ps with
          log := log
          viewNum := w
          status := .normal
          lastNormalView := w
          commitNum := max ps.commitNum k } ∧
      s'.msgs = s.msgs ++ (if k < log.length then [.prepareOk w log.length p.val] else [])

/-! ## State transfer (§7) -/

/-- §5.1, §7 case 2: a normal replica hears of a later view, moves to it and asks for its state. -/
def laterView : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧
    ∃ m w, m ∈ s.msgs ∧ normalMsgView m = some w ∧ ps.viewNum < w ∧
      s'.procs = update s.procs p
        { ps with
          viewNum := w
          status := .viewChange
          lastNormalView := ps.viewNum
          dvcSent := false } ∧
      s'.msgs = s.msgs ++ [.getState w ps.commitNum p.val]

/-- §7 case 1: a normal replica asks for the requests after its op-number. -/
def requestState : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧ s'.procs = s.procs ∧
    s'.msgs = s.msgs ++ [.getState ps.viewNum ps.log.length p.val]

/-- §7: a normal replica in view `v` answers GET-STATE `v, n', i`. -/
def answerGetState : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧
    ∃ n' i, Msg.getState ps.viewNum n' i ∈ s.msgs ∧ i ≠ p.val ∧ n' ≤ ps.log.length ∧
      s'.procs = s.procs ∧
      s'.msgs = s.msgs ++ [.newState ps.viewNum (ps.log.drop n') ps.log.length ps.commitNum i]

/--
§7: a replica installs a NEW-STATE for its view, sent for its op-number
(case 1) or, while it waits after a later view (case 2), for its
commit-number. (correction) It then acknowledges its new op-number with a
PREPARE-OK, as §6.4 has replicas do after START-VIEW.
-/
def acceptNewState : Prop :=
  let ps := s.procs p
  ∃ l n k, Msg.newState ps.viewNum l n k p.val ∈ s.msgs ∧ l.length ≤ n ∧
    ((ps.status = .normal ∧ n - l.length = ps.log.length ∧
        s'.procs = update s.procs p
          { ps with log := ps.log ++ l, commitNum := max ps.commitNum k }) ∨
      (ps.status = .viewChange ∧ n - l.length = ps.commitNum ∧
        s'.procs = update s.procs p
          { ps with
            log := ps.log.take ps.commitNum ++ l
            status := .normal
            lastNormalView := ps.viewNum
            commitNum := max ps.commitNum k })) ∧
    s'.msgs = s.msgs ++ [.prepareOk ps.viewNum n p.val]

/-! ## Recovery (§8) -/

/--
§8 (correction): a replica crashes and restarts from its disk. It wrote its
state there before sending anything, so it comes back with all of it: to the
protocol a restart changes nothing.
-/
def restart : Prop :=
  (s.procs p).status ≠ .recovering ∧ s'.procs = s.procs ∧ s'.msgs = s.msgs

/--
The paper's §4.3 step 1, without disk: a replica crashes and restarts. It
loses its state but for the nonce counter, and sends RECOVERY. At most `f`
replicas are recovering at a time (§1).
-/
def crashDiskless : Prop :=
  let ps := s.procs p
  ps.status ≠ .recovering ∧
    ((replicas c).filter fun q => (s.procs q).status == .recovering).length < c.f ∧
    s'.procs = update s.procs p
      { viewNum := 0, status := .recovering, log := [], commitNum := 0, lastNormalView := 0,
        dvcSent := false, nonce := ps.nonce + 1 } ∧
    s'.msgs = s.msgs ++ [.recovery p.val (ps.nonce + 1)]

/-- The paper's §4.3 step 2: a normal replica answers RECOVERY; only a primary sends its log. -/
def answerRecovery : Prop :=
  let ps := s.procs p
  ps.status = .normal ∧
    ∃ i x, Msg.recovery i x ∈ s.msgs ∧ i ≠ p.val ∧ s'.procs = s.procs ∧
      s'.msgs = s.msgs ++
        [.recoveryResponse ps.viewNum x
          (if primary c ps.viewNum = p then some (ps.log, ps.commitNum) else none) p.val i]

/--
The paper's §4.3 step 3: with RECOVERY-RESPONSEs for its nonce from `f + 1` different
replicas, including the primary of the latest view among them, take that
primary's state.
-/
def recover : Prop :=
  let ps := s.procs p
  let responses := s.msgs.filterMap (recoveryFrom p.val ps.nonce)
  let vmax := (responses.map Prod.snd).foldl max 0
  ps.status = .recovering ∧ card (responses.map Prod.fst) ≥ c.f + 1 ∧
    ∃ log k, Msg.recoveryResponse vmax ps.nonce (some (log, k)) (primary c vmax).val p.val
        ∈ s.msgs ∧
      s'.procs = update s.procs p
        { ps with
          viewNum := vmax
          status := .normal
          log := log
          commitNum := k
          lastNormalView := vmax } ∧
      s'.msgs = s.msgs

/-- A step of replica `p` other than a crash. -/
def Step : Prop :=
  clientRequest p s s' ∨ sendCommit p s s' ∨ commitOps p s s' ∨ acceptPrepare p s s' ∨
    acceptCommit p s s' ∨ timeout p s s' ∨ higherViewChange p s s' ∨
    sendDoViewChange p s s' ∨ startView p s s' ∨ acceptStartView p s s' ∨
    laterView p s s' ∨ requestState p s s' ∨ answerGetState p s s' ∨
    acceptNewState p s s'

/-- The paper's diskless recovery, steps 2 and 3. -/
def PaperRecovery : Prop := answerRecovery p s s' ∨ recover p s s'

/--
A crash in the middle of a step's write to disk, between its log and the rest
of its state. The replica restarts with the log the step wrote and everything
else as before the step, and none of the step's messages sent. §8
(correction) rules this out by writing both at once; `NextTorn` allows it,
to show why (`Vrr/TornWrite.lean`).
-/
def tornRestart : Prop :=
  ∃ s'' : Sys c Cmd, Step p s s'' ∧
    s'.procs = update s.procs p { s.procs p with log := (s''.procs p).log } ∧
    s'.msgs = s.msgs

end actions

/-! ## Behaviours -/

def initProc : ProcState Cmd :=
  { viewNum := 0, status := .normal, log := [], commitNum := 0, lastNormalView := 0,
    dvcSent := false, nonce := 0 }

def Init (s : Sys c Cmd) : Prop := s.msgs = [] ∧ s.procs = fun _ => initProc

/-- Any step, crashes and restarts from disk included. -/
def Next (s s' : Sys c Cmd) : Prop := ∃ p, Step p s s' ∨ restart p s s'

/-- A step that is not a crash. -/
def NextNoCrash (s s' : Sys c Cmd) : Prop := ∃ p, Step p s s'

inductive Reachable : Sys c Cmd → Prop where
  | init {s} : Init s → Reachable s
  | step {s s'} : Reachable s → Next s s' → Reachable s'

/-- States of behaviours without crashes. -/
inductive ReachableNoCrash : Sys c Cmd → Prop where
  | init {s} : Init s → ReachableNoCrash s
  | step {s s'} : ReachableNoCrash s → NextNoCrash s s' → ReachableNoCrash s'

/-- Any step, with crashes that may tear a step's write to disk. -/
def NextTorn (s s' : Sys c Cmd) : Prop := ∃ p, Step p s s' ∨ restart p s s' ∨ tornRestart p s s'

inductive ReachableTorn : Sys c Cmd → Prop where
  | init {s} : Init s → ReachableTorn s
  | step {s s'} : ReachableTorn s → NextTorn s s' → ReachableTorn s'

/-- A step under the paper's rules as written: crashes lose state, and §4.3 recovers it. -/
def NextPaper (s s' : Sys c Cmd) : Prop :=
  ∃ p, Step p s s' ∨ PaperRecovery p s s' ∨ crashDiskless p s s'

inductive ReachablePaper : Sys c Cmd → Prop where
  | init {s} : Init s → ReachablePaper s
  | step {s s'} : ReachablePaper s → NextPaper s s' → ReachablePaper s'

/-! ## Properties (§9) -/

/-- The committed prefix of a replica (§9). -/
def committed (ps : ProcState Cmd) : List Cmd := ps.log.take ps.commitNum

/-- S1 Agreement: of any two committed prefixes, one is a prefix of the other. -/
def Agreement (s : Sys c Cmd) : Prop :=
  ∀ a b, committed (s.procs a) <+: committed (s.procs b) ∨
    committed (s.procs b) <+: committed (s.procs a)

/--
S2 Survival: what a replica committed while last normal in some view is in
the log of every replica normal in a later view.
-/
def Survival (s : Sys c Cmd) : Prop :=
  ∀ a b, (s.procs b).status = .normal →
    (s.procs a).lastNormalView < (s.procs b).viewNum →
    committed (s.procs a) <+: (s.procs b).log

/-- S3 Quorum: every committed prefix is held by `f + 1` different replicas. -/
def Quorum (s : Sys c Cmd) : Prop :=
  ∀ a, ∃ Q : List (Replica c), Q.Nodup ∧ c.f + 1 ≤ Q.length ∧
    ∀ b ∈ Q, committed (s.procs a) <+: (s.procs b).log

/-- S4 One history per view: START-VIEWs for a view agree, and so do PREPAREs for an op. -/
def OneHistory (s : Sys c Cmd) : Prop :=
  (∀ v L k L' k', Msg.startView v L k ∈ s.msgs → Msg.startView v L' k' ∈ s.msgs →
    L = L' ∧ k = k') ∧
  (∀ v cmd n k cmd' k', Msg.prepare v cmd n k ∈ s.msgs → Msg.prepare v cmd' n k' ∈ s.msgs →
    cmd = cmd')

/-- I2, I6 and duplicate-free logs, for every replica. -/
def WellFormed (s : Sys c Cmd) : Prop :=
  ∀ p, (s.procs p).commitNum ≤ (s.procs p).log.length ∧
    (s.procs p).lastNormalView ≤ (s.procs p).viewNum ∧
    ((s.procs p).status = .normal → (s.procs p).lastNormalView = (s.procs p).viewNum) ∧
    (s.procs p).log.Nodup

/-- M1, M2: views never decrease, and committed prefixes only grow. -/
def Monotone (s s' : Sys c Cmd) : Prop :=
  ∀ p, (s.procs p).viewNum ≤ (s'.procs p).viewNum ∧
    (s.procs p).commitNum ≤ (s'.procs p).commitNum ∧
    committed (s.procs p) <+: committed (s'.procs p)

end Vrr
