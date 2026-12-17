/-
Lean port of `ViewStampedReplication.tla` from
https://github.com/pkj415/ViewStamped-Replication-TLA (commit 9c0685b),
by pkj415. The original carries no license.

It models VR Revisited (Liskov & Cowling, MIT-CSAIL-TR-2012-021, in
`papers/`): normal operation, view change and recovery. It leaves out the
client table, state transfer and reconfiguration, as the original does.

## How the TLA+ maps to Lean

* TLA+ variables become fields of `State`. An action is a relation
  `State → State → Prop` between a state and its successor (TLA+'s primed
  variables). Every action of `VRNext` fixes both `procs'` and `msgs'`, as
  each TLA+ action fixes `processState'` and `messages'`, through
  assignments or `UNCHANGED`.
* Records become structures, and the union of message record types becomes
  the inductive `Msg`. RECOVERYRESPONSE has two record shapes in TLA+ (with
  and without `log` and `commit_num`), so it has two constructors.
  `from` is a Lean keyword, so the sender field is named `sender`.
* `messages` is a set in TLA+. Here it is a list that only grows:
  membership means the same thing, and set cardinality is the length of the
  list with duplicates removed (`card`).
* Process ids are `Fin c.numProcesses`. Ids inside messages are `Nat`, as
  they are integers in TLA+.
* `CHOOSE x ∈ S : P(x)` picks one fixed witness. Where several messages
  satisfy `P`, this port lets any of them be picked (`∃`). This allows
  every behaviour the original allows, and possibly more, so safety proved
  here holds for the original too.
* `Assert` in `VRNextExt` makes TLC report an error. Here it is the
  separate property `NoFork`, to be proved of every reachable step.
* Fairness (`WF_vars`) only matters for liveness, which the original does
  not check, so it is left out.
* Integer subtraction `log_num - 1` is written `log.length + 1 = log_num`,
  to avoid truncated natural subtraction.
-/

import VsrTla.LinearizableOrdering

namespace VsrTla

/-- The `CONSTANT`s that bound the model. `ClientCommands` is the type `Cmd`. -/
structure Config where
  numProcesses : Nat
  maxViewNum : Nat
  maxFailures : Nat
  numProcesses_pos : 0 < numProcesses

inductive Status where
  | normal
  | viewChange
  | doViewChangeSent
  | recovering
  deriving DecidableEq, Repr

/-- One element of `processState`. -/
structure ProcState (Cmd : Type) where
  viewNum : Nat
  commitNum : Nat
  status : Status
  lastActiveViewNum : Nat
  log : List Cmd
  nonce : Nat
  deriving DecidableEq, Repr

/-- The message records of `VRTypeOk`. -/
inductive Msg (Cmd : Type) where
  | prepare (cmd : Cmd) (viewNum commitNum logNum : Nat)
  | prepareOk (sender viewNum logNum : Nat)
  | commit (viewNum commitNum : Nat)
  | startViewChange (sender viewNum : Nat)
  | doViewChange (sender viewNum : Nat) (log : List Cmd) (commitNum lastActiveViewNum : Nat)
  | startView (log : List Cmd) (viewNum commitNum : Nat)
  | recovery (sender nonce : Nat)
  /-- RECOVERYRESPONSE as the leader sends it, with log and commit number. -/
  | recoveryResponseLeader (sender to viewNum commitNum : Nat) (log : List Cmd) (nonce : Nat)
  /-- RECOVERYRESPONSE as any other process sends it. -/
  | recoveryResponse (sender to viewNum nonce : Nat)
  deriving DecidableEq, Repr

/-- `processState` and `messages`, the variables `VRNext` changes. -/
structure Sys (c : Config) (Cmd : Type) where
  procs : Fin c.numProcesses → ProcState Cmd
  msgs : List (Msg Cmd)

/-- All variables: `processState`, `messages` and `ordering`. -/
structure State (c : Config) (Cmd : Type) extends Sys c Cmd where
  ordering : List Cmd

variable {c : Config} {Cmd : Type} [DecidableEq Cmd]

/-! ## Utility operators -/

/-- `[f EXCEPT ![p] = v]`. -/
def update {α β : Type} [DecidableEq α] (f : α → β) (a : α) (b : β) : α → β :=
  fun x => if x = a then b else f x

/-- `Cardinality` of a set of messages, given as a list that may repeat. -/
def card {α : Type} [DecidableEq α] (xs : List α) : Nat := xs.eraseDups.length

/-- The process ids `0..NumProcesses-1`. -/
def pids (c : Config) : List (Fin c.numProcesses) := List.finRange c.numProcesses

/-- The process whose id is `v % NumProcesses`, the leader of view `v`. -/
def leaderOf (c : Config) (v : Nat) : Fin c.numProcesses :=
  ⟨v % c.numProcesses, Nat.mod_lt _ c.numProcesses_pos⟩

/-- `isLeader(p)`: `p` thinks it is the leader. -/
def isLeader (s : Sys c Cmd) (p : Fin c.numProcesses) : Prop :=
  (s.procs p).viewNum % c.numProcesses = p.val

/-! ## Normal case operation -/

def sendPrepares (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  ∃ cmd : Cmd,
    cmd ∉ ps.log ∧
      s'.procs = update s.procs p { ps with log := ps.log ++ [cmd] } ∧
      s'.msgs = s.msgs ++ [.prepare cmd ps.viewNum ps.commitNum (ps.log.length + 1)]

def sendCommits (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  -- WfSimplifier condition
  .commit ps.viewNum ps.commitNum ∉ s.msgs ∧
    s'.msgs = s.msgs ++ [.commit ps.viewNum ps.commitNum] ∧
    s'.procs = s.procs

def isPrepareOkFor (viewNum logNum : Nat) : Msg Cmd → Bool
  | .prepareOk _ v ln => v == viewNum && ln == logNum
  | _ => false

/--
At least `NumProcesses / 2` PREPAREOKs. The leader's own implicit PREPAREOK
completes the majority.
-/
def majorityPrepareOks (s : Sys c Cmd) (p : Fin c.numProcesses) (logNum : Nat) : Prop :=
  card (s.msgs.filter (isPrepareOkFor (s.procs p).viewNum logNum)) ≥ c.numProcesses / 2

def advanceCommit (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  ∃ logNum,
    ps.commitNum + 1 ≤ logNum ∧ logNum ≤ ps.log.length ∧
      majorityPrepareOks s p logNum ∧
      s'.procs = update s.procs p { ps with commitNum := logNum } ∧
      s'.msgs = s.msgs

def acceptPrepare (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  ∃ cmd viewNum commitNum logNum,
    .prepare cmd viewNum commitNum logNum ∈ s.msgs ∧
      ps.viewNum = viewNum ∧
      ps.log.length + 1 = logNum ∧
      -- The process's commit_num may exceed the message's, as when an older
      -- leader receives a START-VIEW message.
      s'.procs = update s.procs p
        { ps with log := ps.log ++ [cmd], commitNum := max commitNum ps.commitNum } ∧
      s'.msgs = s.msgs ++ [.prepareOk p.val ps.viewNum (ps.log.length + 1)]

def acceptCommit (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  ∃ viewNum commitNum,
    .commit viewNum commitNum ∈ s.msgs ∧
      ps.viewNum = viewNum ∧
      ps.log.length ≥ commitNum ∧
      ps.commitNum < commitNum ∧
      s'.procs = update s.procs p { ps with commitNum := commitNum } ∧
      s'.msgs = s.msgs

/-- A RECOVERYRESPONSE from `sender` to `to` in view `viewNum` with `nonce`, of either shape. -/
def isRecoveryResponseMatching (sender to viewNum nonce : Nat) : Msg Cmd → Bool
  | .recoveryResponseLeader f t v _ _ n => f == sender && t == to && v == viewNum && n == nonce
  | .recoveryResponse f t v n => f == sender && t == to && v == viewNum && n == nonce
  | _ => false

/--
Respond to a RECOVERY message. The leader's response carries its log; the
WfSimplifier condition for any other process's response matches responses
of both shapes, as `subsetOfMsgs` only compares the fields it is given.
-/
def respondToRecovery (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  ∃ sender nonce,
    .recovery sender nonce ∈ s.msgs ∧
      s'.procs = s.procs ∧
      ((isLeader s p ∧
          .recoveryResponseLeader p.val sender ps.viewNum ps.commitNum ps.log nonce ∉ s.msgs ∧
          s'.msgs = s.msgs ++
            [.recoveryResponseLeader p.val sender ps.viewNum ps.commitNum ps.log nonce]) ∨
        (¬ isLeader s p ∧
          (s.msgs.filter (isRecoveryResponseMatching p.val sender ps.viewNum nonce)) = [] ∧
          s'.msgs = s.msgs ++ [.recoveryResponse p.val sender ps.viewNum nonce]))

def normalCaseOperation (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  (isLeader s p ∧ sendPrepares p s s') ∨
    (isLeader s p ∧ sendCommits p s s') ∨
    -- The leader may advance its commit number non-sequentially.
    (isLeader s p ∧ advanceCommit p s s') ∨
    (¬ isLeader s p ∧ (acceptPrepare p s s' ∨ acceptCommit p s s')) ∨
    respondToRecovery p s s'

/-! ## View change -/

def sendStartViewChange (p : Fin c.numProcesses) (newViewNum : Nat) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  newViewNum > ps.viewNum ∧
    s'.procs = update s.procs p { ps with status := .viewChange, viewNum := newViewNum } ∧
    s'.msgs = s.msgs ++ [.startViewChange p.val newViewNum]

def doViewChangeOf (p : Fin c.numProcesses) (ps : ProcState Cmd) : Msg Cmd :=
  .doViewChange p.val ps.viewNum ps.log ps.commitNum ps.lastActiveViewNum

def updateBasedOnStartView (p : Fin c.numProcesses) (log : List Cmd) (viewNum commitNum : Nat)
    (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  -- `p` may have been a leader with a commit_num above the message's.
  s'.procs = update s.procs p
    { ps with
      status := .normal
      commitNum := max commitNum ps.commitNum
      log := log
      lastActiveViewNum := viewNum
      viewNum := viewNum } ∧
    -- PREPAREOKs for the uncommitted entries, `commitNum+1..Len(log)`.
    s'.msgs = s.msgs ++
      (List.range (log.length - commitNum)).map
        (fun i => .prepareOk p.val viewNum (commitNum + 1 + i))

def isStartViewChangeFor (viewNum : Nat) (p : Fin c.numProcesses) : Msg Cmd → Bool
  | .startViewChange f v => v == viewNum && f != p.val
  | _ => false

def viewChangeTransitions (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  -- Timer-triggered view change, by a process that does not think it leads.
  (ps.status ≠ .viewChange ∧ ¬ isLeader s p ∧ ps.viewNum + 1 ≤ c.maxViewNum ∧
      sendStartViewChange p (ps.viewNum + 1) s s') ∨
    -- A majority said view change: send DO-VIEW-CHANGE.
    (ps.status = .viewChange ∧
      card (s.msgs.filter (isStartViewChangeFor ps.viewNum p)) ≥ c.numProcesses / 2 ∧
      s'.msgs = s.msgs ++ [doViewChangeOf p ps] ∧
      s'.procs = update s.procs p { ps with status := .doViewChangeSent }) ∨
    -- A START-VIEW-CHANGE for a higher view.
    (∃ sender viewNum, .startViewChange sender viewNum ∈ s.msgs ∧ viewNum > ps.viewNum ∧
      sendStartViewChange p viewNum s s') ∨
    -- A START-VIEW for a higher view, or for this view when not normal.
    (∃ log viewNum commitNum, .startView log viewNum commitNum ∈ s.msgs ∧
      (viewNum > ps.viewNum ∨ (ps.status ≠ .normal ∧ viewNum = ps.viewNum)) ∧
      updateBasedOnStartView p log viewNum commitNum s s')

def isDoViewChangeFor (viewNum : Nat) : Msg Cmd → Bool
  | .doViewChange _ v _ _ _ => v == viewNum
  | _ => false

/--
`recvMajortiyDoViewChange`: a majority of DO-VIEW-CHANGEs for view `v`.
Starts view `v` from the one with the highest `last_active_view_num`, and
of those the longest log.
-/
def recvMajorityDoViewChange (p : Fin c.numProcesses) (v : Nat) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  card (s.msgs.filter (isDoViewChangeFor v)) ≥ c.numProcesses / 2 + 1 ∧
    ∃ sender log commitNum lastActive,
      .doViewChange sender v log commitNum lastActive ∈ s.msgs ∧
        (∀ sender₂ log₂ commitNum₂ lastActive₂,
          .doViewChange sender₂ v log₂ commitNum₂ lastActive₂ ∈ s.msgs →
            lastActive > lastActive₂ ∨ (lastActive = lastActive₂ ∧ log.length ≥ log₂.length)) ∧
        s'.procs = update s.procs p
          { ps with
            viewNum := v
            status := .normal
            log := log
            commitNum := commitNum
            lastActiveViewNum := v } ∧
        s'.msgs = s.msgs ++ [.startView log v commitNum]

/-! ## Failure and recovery -/

/--
`FailuresTriggeredTillNow`. Kept as in the original, which sums the *set*
of nonces (so equal nonces count once) and the *ids* of recovering
processes. It only bounds how many failures a behaviour may contain.
-/
def failuresTriggeredTillNow (s : Sys c Cmd) : Nat :=
  ((pids c).map (fun p => (s.procs p).nonce)).eraseDups.sum +
    (((pids c).filter (fun p => (s.procs p).status == .recovering)).map Fin.val).sum

/-- A process fails, losing all state but its nonce, and sends RECOVERY. -/
def failNode (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  failuresTriggeredTillNow s < c.maxFailures ∧
    s'.procs = update s.procs p
      { ps with
        commitNum := 0
        viewNum := 0
        lastActiveViewNum := 0
        log := []
        status := .recovering } ∧
    s'.msgs = s.msgs ++ [.recovery p.val ps.nonce]

def recoveryResponseFor (p : Fin c.numProcesses) (nonce : Nat) :
    Msg Cmd → Option (Nat × Nat)
  | .recoveryResponseLeader f t v _ _ n => if t = p.val ∧ n = nonce then some (f, v) else none
  | .recoveryResponse f t v n => if t = p.val ∧ n = nonce then some (f, v) else none
  | _ => none

/--
`Recover`: with RECOVERYRESPONSEs for its nonce from a majority, `p`
adopts the log of the leader of the highest view among them. Becoming
normal and incrementing the nonce are one step, as in the original.
-/
def recover (p : Fin c.numProcesses) (s s' : Sys c Cmd) : Prop :=
  let ps := s.procs p
  let responses := s.msgs.filterMap (recoveryResponseFor p ps.nonce)
  let maxViewNum := (responses.map Prod.snd).foldl max 0
  card (responses.map Prod.fst) ≥ c.numProcesses / 2 + 1 ∧
    ∃ commitNum log,
      .recoveryResponseLeader (maxViewNum % c.numProcesses) p.val maxViewNum commitNum log
          ps.nonce ∈ s.msgs ∧
        s'.procs = update s.procs p
          { ps with
            viewNum := maxViewNum
            status := .normal
            log := log
            commitNum := commitNum
            lastActiveViewNum := maxViewNum
            nonce := ps.nonce + 1 } ∧
        s'.msgs = s.msgs

/-! ## Specification -/

def initProc : ProcState Cmd :=
  { viewNum := 0, log := [], commitNum := 0, status := .normal, lastActiveViewNum := 0, nonce := 0 }

/-- `VRInit`. -/
def Init (s : State c Cmd) : Prop :=
  s.msgs = [] ∧ s.procs = (fun _ => initProc) ∧ s.ordering = []

/-- `VRNext`. -/
def VRNext (s s' : Sys c Cmd) : Prop :=
  (∃ p, (s.procs p).status = .normal ∧ normalCaseOperation p s s') ∨
    (∃ p, (s.procs p).status ≠ .recovering ∧ viewChangeTransitions p s s') ∨
    (∃ p, (s.procs p).status ≠ .recovering ∧
      ∃ v, v ≤ c.maxViewNum ∧
        (v > (s.procs p).viewNum ∨
          (v = (s.procs p).viewNum ∧ (s.procs p).status ≠ .normal)) ∧
        v % c.numProcesses = p.val ∧
        recvMajorityDoViewChange p v s s') ∨
    ((((pids c).filter (fun p => (s.procs p).status == .recovering)).length <
        (c.numProcesses - 1) / 2) ∧
      ∃ p, (s.procs p).status ≠ .recovering ∧ failNode p s s') ∨
    (∃ p, (s.procs p).status = .recovering ∧ recover p s s')

/-- `LatestActiveViewNum`, the highest `last_active_view_num`. -/
def latestActiveViewNum (procs : Fin c.numProcesses → ProcState Cmd) : Nat :=
  ((pids c).map (fun p => (procs p).lastActiveViewNum)).foldl max 0

/-- The committed prefix of the leader of the latest active view. -/
def mayBeNewOrdering (procs : Fin c.numProcesses → ProcState Cmd) : List Cmd :=
  let leader := procs (leaderOf c (latestActiveViewNum procs))
  leader.log.take leader.commitNum

/--
`VRNextExt`: `VRNext`, with `ordering` set to the committed prefix of the
leader of the latest active view, if it is longer. If that leader is
recovering, `ordering` stays until a new leader is normal.
-/
def ExtNext (s s' : State c Cmd) : Prop :=
  VRNext s.toSys s'.toSys ∧
    let leader := s'.procs (leaderOf c (latestActiveViewNum s'.procs))
    let newOrdering := mayBeNewOrdering s'.procs
    (leader.status ≠ .recovering ∧
        (if s.ordering.length < newOrdering.length
          then s'.ordering = newOrdering
          else s'.ordering = s.ordering)) ∨
      (leader.status = .recovering ∧ s'.ordering = s.ordering)

/--
The `Assert` in `VRNextExt`: when the ordering is not extended, the
leader's committed prefix is a prefix of it ("Old leader forked commit
list").
-/
def NoFork (s s' : State c Cmd) : Prop :=
  let leader := s'.procs (leaderOf c (latestActiveViewNum s'.procs))
  let newOrdering := mayBeNewOrdering s'.procs
  leader.status ≠ .recovering → ¬ (s.ordering.length < newOrdering.length) →
    newOrdering <+: s.ordering

/-- The states of behaviours of `VRInit /\ [][VRNextExt]_vars`. -/
inductive Reachable : State c Cmd → Prop where
  | init {s} : Init s → Reachable s
  | step {s s'} : Reachable s → ExtNext s s' → Reachable s'

/-! ## Invariants -/

/-- `VRTypeOk`, for what Lean's types do not already ensure. -/
def TypeOK (s : State c Cmd) : Prop :=
  ∀ p,
    (s.procs p).viewNum ≤ c.maxViewNum ∧
      (s.procs p).lastActiveViewNum ≤ c.maxViewNum ∧
      (s.procs p).log.Nodup ∧
      (s.procs p).nonce ≤ c.maxFailures

def committed (ps : ProcState Cmd) : List Cmd := ps.log.take ps.commitNum

/-- `PrefixLogConsistency`: of any two committed prefixes, one extends the other. -/
def PrefixLogConsistency (s : State c Cmd) : Prop :=
  ∀ a b, committed (s.procs a) <+: committed (s.procs b) ∨
    committed (s.procs b) <+: committed (s.procs a)

/--
`ViewNumCommitNumInv`: a normal process in a higher view has a log at
least as long as the commit number of a normal process in a lower one.
-/
def ViewNumCommitNumInv (s : State c Cmd) : Prop :=
  ∀ a b, a ≠ b →
    (s.procs a).status = .normal → (s.procs b).status = .normal →
    (s.procs a).viewNum < (s.procs b).viewNum →
    (s.procs a).commitNum ≤ (s.procs b).log.length

/-! ## Proof obligations

What TLC checks of the original, stated for every configuration and every
type of commands rather than one bounded model.
-/

/-- The invariants hold in every reachable state. -/
def Safety (c : Config) (Cmd : Type) [DecidableEq Cmd] : Prop :=
  ∀ s : State c Cmd, Reachable s →
    TypeOK s ∧ PrefixLogConsistency s ∧ ViewNumCommitNumInv s

/-- The `Assert` never fails. -/
def NeverForks (c : Config) (Cmd : Type) [DecidableEq Cmd] : Prop :=
  ∀ s s' : State c Cmd, Reachable s → ExtNext s s' → NoFork s s'

/--
`LnCompliant`: every behaviour, seen through `ordering`, is a behaviour of
`LinearizableOrdering`.
-/
def Refines (c : Config) (Cmd : Type) [DecidableEq Cmd] : Prop :=
  (∀ s : State c Cmd, Init s → LnInit s.ordering) ∧
    ∀ s s' : State c Cmd, Reachable s → ExtNext s s' →
      LnNext s.ordering s'.ordering ∨ s'.ordering = s.ordering

omit [DecidableEq Cmd] in
theorem init_refines (s : State c Cmd) (h : Init s) : LnInit s.ordering := h.2.2

end VsrTla
