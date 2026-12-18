# Viewstamped Replication: Specification

## 0. Source and Scope

This document distills the protocol described in:

> Barbara Liskov and James Cowling. *Viewstamped Replication Revisited*.
> MIT-CSAIL-TR-2012-021, July 2012
> ([`papers/vr-revisited.pdf`](papers/vr-revisited.pdf)).

References of the form **[VRR §4.2]** point into that paper. It is the
authority: if this document and the paper disagree, the paper is right and
this document is wrong.

Every rule is stated as a precondition and an effect on replica state, and
every correctness property as a predicate over replica states. That makes the
rules precise enough to check an implementation against. Where the paper
leaves a detail implicit ("the presentation ignores minor details", VRR §4.1,
§4.2) and a precise statement is needed, the rule is marked
**(refinement)**. A refinement only makes explicit what the paper's
correctness argument [VRR §8] already relies on. It never adds behaviour.

Where the paper's rules as written lose committed operations or can stop
making progress, this document departs from them. Each such rule is marked
**(correction)** and comes with the counterexample that makes it necessary.
A correction changes as little as possible, so that the argument of VRR §8
goes through. These are the only deviations from the paper:

| Section | Paper | Here | Why |
|---|---|---|---|
| §7 case 2 | A replica that hears of a later view cuts its log back to its `commit_number` at once. | It waits in view-change, keeps its log, and replaces the entries after `commit_number` only when NEW-STATE arrives. | Safety: cutting the log early can lose a committed operation (5-replica counterexample in §7). |
| §7 | A replica that installs NEW-STATE sends nothing. | It sends PREPARE-OK for its new op-number, as §6.4 does after START-VIEW. | Liveness: otherwise, with exactly `f + 1` replicas up, the primary can wait forever for that backup's acknowledgement (§7). |
| §8 | A crashed replica recovers its state from the others, without disk. | A replica writes its state, log included, to disk in one atomic write before sending anything, and restarts from it. | Safety: diskless recovery can lose a committed operation, and a write torn between the log and the rest gives two PREPAREs for one op-number (3-replica counterexamples in §8). |

How a particular implementation conforms to this specification is recorded
separately, in [`CONFORMANCE.md`](CONFORMANCE.md), which follows the same
section numbering.

| Paper section | Topic | Covered here |
|---|---|---|
| §2 | Assumptions, replica groups | §1 |
| §4 | Configuration, replica state, messages | §2–§4 |
| §4.1 | Normal operation | §5 |
| §4.2 | View changes | §6 |
| §5.2 | State transfer | §7 |
| §4.3, §4.5 | Recovery, client recovery | §8 |
| §8 | Correctness | §9 |
| §3, §4.4 | Service requirements | §10 |
| §5.1, §5.3 | Checkpoints, log suffixes in DO-VIEW-CHANGE | Not covered |
| §6 | Optimizations (witnesses, batching, fast reads) | Not covered |
| §7 | Reconfiguration | Not covered: the configuration is fixed |

---

## 1. System Model [VRR §2.1, §2.2]

- **Failures.** Nodes fail only by crashing. A node is either working
  correctly or stopped. There are no Byzantine failures.
- **Network.** Asynchronous. Messages may be **lost, delivered late,
  delivered out of order, and delivered more than once**. A message that is
  sent repeatedly is eventually delivered. Every rule below must stay safe
  under all of these behaviours. The network is not assumed to be under
  attack.
- **Replica group.** The protocol is described for a group of exactly
  `n = 2f + 1` replicas, which tolerates `f` faulty replicas. A **quorum** is
  any `f + 1` distinct replicas. Any two quorums intersect (the *quorum
  intersection property*). For a group of size `K` that is not of the form
  `2f + 1`, `f` is the largest value with `2f + 1 <= K`, and a quorum has
  `K - f` replicas. A larger group needs larger quorums but tolerates no more
  failures [VRR §2.2].
- **Determinism.** Replicas start in the same initial state, and operations
  are deterministic [VRR §3, §4.4].

---

## 2. Configuration and Primary Selection [VRR §4]

The **configuration** is a sorted array of the `2f + 1` replicas. The paper
sorts by IP address; any total order works, as long as every replica and
client computes the same one. A replica's **replica number** is its index in
the configuration.

```
primary(v) = configuration[v mod n]
```

The primary is chosen round-robin. Its identity is not recorded in the state:
it is always computed from the view number and the configuration.

---

## 3. Replica State [VRR Fig. 2]

| Variable | Initial value | Meaning |
|---|---|---|
| `configuration` | given | The sorted replica array (§2). |
| `replica_number` | given | This replica's index in `configuration`. |
| `view_number` | 0 | The current view. |
| `status` | normal | One of `normal`, `view-change`, `recovering`. |
| `op_number` | 0 | The op-number assigned to the most recently received request. |
| `log` | empty | `op_number` entries, holding the requests received so far, in their assigned order. |
| `commit_number` | 0 | The op-number of the most recently committed operation. |
| `client_table` | empty | For each client: the number of its most recent request and, if that request has been executed, the result sent for it. |
| `last_normal_view` | 0 | The latest view in which `status` was `normal`. This is the `v'` of DO-VIEW-CHANGE [VRR §4.2 step 2]. **(refinement: the paper defines the value but does not list it in Fig. 2)** |

**Log entries.** Entry `log[i]` holds the request assigned op-number `i`.
For stating the invariants of §9 it is convenient to also record, with each
entry, the view in which that op-number was assigned. The pair
`(view, op-number)` is the entry's **viewstamp** [VRR §4.2]. Two operations
can be assigned the same op-number only across a view change, and then the
one from the later view prevails [VRR §4.2].

**Quorum bookkeeping (refinement).** The paper requires responses "from
different replicas" (f PREPARE-OKs from different backups, f+1 DO-VIEW-CHANGEs
from different replicas, and so on). Because messages can be duplicated
(§1), this bookkeeping is a **set of distinct replicas**, never a count of
messages:

| Variable | Held by | Meaning |
|---|---|---|
| `prepare_oks[n]` | primary | Replicas known to have prepared op `n` in the current view, the primary included. |
| `start_view_changes[v]` | any replica | Replicas from which a START-VIEW-CHANGE for view `v` has been received. |
| `do_view_changes[v]` | `primary(v)` | DO-VIEW-CHANGE messages for view `v`, at most one per sending replica. |

### 3.1 Structural invariants

These hold in every reachable state of every replica:

- **I1** The log has exactly `op_number` entries, numbered `1 .. op_number`.
- **I2** `commit_number <= op_number`.
- **I3** The service has executed exactly the operations in
  `log[1 .. commit_number]`, in order, each exactly once.
- **I4** Every entry's view is at most `view_number`.
- **I5** Entry views do not decrease along the log.
- **I6** `last_normal_view <= view_number`, and if `status` is `normal` then
  `last_normal_view = view_number`.

---

## 4. Messages [VRR §4]

Every message from one replica to another carries the sender's current
`view_number`, written `v` [VRR §4.1].

| Message | Fields | From → To |
|---|---|---|
| REQUEST | `op, c, s` | client → primary (on retry: all replicas) |
| PREPARE | `v, m, n, k` | primary → other replicas |
| PREPARE-OK | `v, n, i` | backup → primary |
| REPLY | `v, s, x` | primary → client |
| COMMIT | `v, k` | primary → other replicas |
| START-VIEW-CHANGE | `v, i` | replica → all other replicas |
| DO-VIEW-CHANGE | `v, l, v', n, k, i` | replica → new primary |
| START-VIEW | `v, l, n, k` | new primary → other replicas |
| GET-STATE | `v, n', i` | lagging replica → one other replica |
| NEW-STATE | `v, l, n, k` | replica → lagging replica |
| RECOVERY | `i, x` | recovering replica → all other replicas |
| RECOVERY-RESPONSE | `v, x, l, n, k, j` | replica → recovering replica |

`op` is an operation (with its arguments); `c` a client id; `s` a request
number; `m` the client's REQUEST message; `n` and `n'` op-numbers; `k` a
commit-number; `i` and `j` replica numbers; `l` a log; `v'` a
`last_normal_view`; `x` a result (in REPLY) or a nonce (in recovery).

These are all the messages of the protocol. The view change ends when replicas
receive START-VIEW. There are no acknowledgements of START-VIEW-CHANGE or of
START-VIEW.

---

## 5. Normal Operation [VRR §4.1]

### 5.1 Which messages a replica processes

Replicas take part in processing client requests **only when their status is
`normal`** [VRR §4.1]. For PREPARE, PREPARE-OK and COMMIT with view `v`:

- If `status` is not `normal`: drop the message.
- If `v < view_number`: drop it. The sender is behind.
- If `v = view_number`: process it as described below.
- If `v > view_number`: the receiver is behind. It does not process the
  message. It first performs state transfer to view `v` (§7, case 2).

The first rule is essential to safety [VRR §8.1]. Once a replica has started
a view change it must not accept PREPAREs from the old view. Otherwise the old
primary could commit an operation the new primary never learns about.

### 5.2 Client request (primary) [VRR §4.1 steps 1–3]

Only the primary processes requests. **Backups ignore client requests**
[VRR §4.1].

On REQUEST `op, c, s` at the primary, in status `normal`:

1. Compare `s` with `client_table[c]`.
   - If `s` is smaller than the recorded request number: drop the request.
   - If `s` equals the recorded request number and that request has been
     executed: re-send the recorded REPLY.
   - If `s` equals the recorded request number and that request has not been
     executed yet: drop the request **(refinement: "if the request-number s
     isn't bigger than the information in the table it drops the request",
     and only an executed request has a response to re-send)**.
2. Otherwise:
   - `op_number := op_number + 1`; append the request to `log`.
   - `client_table[c] := (s, no result yet)`.
   - `prepare_oks[op_number] := {primary}`.
   - Send PREPARE `v, m, op_number, commit_number` to the other replicas.

### 5.3 PREPARE (backup) [VRR §4.1 step 4]

On PREPARE `v, m, n, k`, if accepted by §5.1:

1. Backups process PREPAREs **in op-number order**. If `n > op_number + 1`,
   the backup waits until it has entries for all earlier requests, doing
   state transfer if needed (§7, case 1). It never adds an entry out of
   order.
2. If `n <= op_number`, the backup already has this entry from this view, and
   it is the same request: within a view only the primary assigns
   op-numbers, and it assigns each one once. The message is a duplicate. The
   backup changes nothing and may re-send PREPARE-OK `v, n, i`
   **(refinement: re-sending is one of the "minor details" VRR §4.1 leaves
   out)**.
3. If `n = op_number + 1`: `op_number := n`; append the request to `log`;
   update `client_table` for the request's client; send PREPARE-OK `v, n, i`
   to the primary.
4. Then apply the commit-number `k` as COMMIT does (§5.5).

Normal operation **never overwrites** a log entry. Logs are replaced only by
START-VIEW (§6.4), state transfer (§7), and recovery (§8).

### 5.4 PREPARE-OK (primary) [VRR §4.1 step 5]

A PREPARE-OK `v, n, i` says that replica `i` has prepared op `n` **and all
earlier operations** [VRR §4.1 step 4].

On PREPARE-OK `v, n, i`, if accepted by §5.1:

1. Add `i` to `prepare_oks[n']` for every uncommitted `n' <= n`.
2. Op `n'` is **committed** once `prepare_oks[n']` holds `f + 1` distinct
   replicas, that is the primary and `f` different backups.
3. Execute committed operations strictly in op-number order. For each
   operation, once all earlier ones have executed: make the up-call to the
   service, set `commit_number` to its op-number, record the result in
   `client_table`, and send REPLY `v, s, x` to the client.

### 5.5 COMMIT (backup) [VRR §4.1 steps 6–7]

On COMMIT `v, k`, if accepted by §5.1, and likewise for the `k` in a PREPARE:

1. If `k <= commit_number`: nothing to do.
2. The backup waits until it has the request in its log, doing state transfer
   if needed (§7, case 1). It never advances `commit_number` past an entry it
   does not have.
3. Execute the operations from `commit_number + 1` up to `k` in order. For
   each: make the up-call, increment `commit_number`, update
   `client_table`. Backups **do not** send replies.

### 5.6 Idle primary [VRR §4.1 step 6, §4.2]

Usually the primary tells backups about commits through the commit-number in
the next PREPARE. If no new client request arrives in time, the primary sends
COMMIT `v, commit_number` instead. **COMMIT also serves as the heartbeat**:
backups expect to hear from the primary regularly, through PREPARE or COMMIT.
If a timeout expires without that, they start a view change (§6.1).

### 5.7 Clients [VRR §4, §4.1, §4.5]

The client-side proxy records the configuration, the view-number it believes
is current, its client id, and its current request number.

- A client has **at most one outstanding request** at a time.
- Later requests have larger request numbers than earlier ones.
- The client sends a request to the primary of the view it believes is
  current. Every REPLY carries the current view-number, so the client can
  keep track of the primary.
- If the client gets no timely reply, it re-sends the request, with the same
  request number, to **all** replicas. That way the request reaches the new
  primary if the group has moved to a later view.
- The client uses the request number to discard duplicate replies.

---

## 6. View Change [VRR §4.2]

**Correctness condition.** Every operation that has been executed by an
up-call at any replica must survive into the next view, in the same order it
had when it was executed [VRR §4.2]. An executed operation was committed, so
at least `f + 1` replicas have it in their logs. The view change gathers logs
from `f + 1` replicas, so by quorum intersection at least one of them has
every committed operation.

### 6.1 Starting a view change [VRR §4.2 step 1]

A replica starts a view change when:

- its timer expires without a PREPARE or COMMIT from the primary of its view,
  in which case the new view is `view_number + 1`; or
- it receives a START-VIEW-CHANGE or DO-VIEW-CHANGE for a view larger than its
  `view_number`, in which case the new view is that message's view.

To start a view change to view `w`:

1. If `status` is `normal`: `last_normal_view := view_number`. Otherwise
   `last_normal_view` is unchanged, because it records the latest view in which
   this replica was actually `normal`.
2. `view_number := w`; `status := view-change`.
3. Send START-VIEW-CHANGE `w, i` to all other replicas.

### 6.2 START-VIEW-CHANGE [VRR §4.2 step 2]

On START-VIEW-CHANGE `w, j`:

- If `w < view_number`: drop it.
- If `w > view_number`: start a view change to `w` (§6.1).
- Add `j` to `start_view_changes[w]`.
- Once `start_view_changes[view_number]` holds `f` replicas **other than this
  one**, send DO-VIEW-CHANGE
  `view_number, log, last_normal_view, op_number, commit_number, i` to
  `primary(view_number)`, once per view. If this replica is the new primary,
  its own DO-VIEW-CHANGE is one of the `f + 1` it waits for (§6.3).

The START-VIEW-CHANGE round cannot be skipped. It ensures that before any
replica commits to a view change, at least `f + 1` replicas know it is
happening, which recovery depends on [VRR §8.2].

### 6.3 DO-VIEW-CHANGE (new primary) [VRR §4.2 steps 3–4]

On DO-VIEW-CHANGE `w, l, v', n, k, j` at `primary(w)`:

- If `w < view_number`: drop it.
- If `w > view_number`: start a view change to `w` (§6.1).
- If view `w` has already started at this replica (`status` is `normal` in
  view `w`): drop it.
- Record the message in `do_view_changes[w]`, keeping **at most one message
  per sender**. The new primary's own message counts once.
- Once `do_view_changes[w]` holds messages from `f + 1` different replicas,
  this replica included:
  1. Take as the new `log` the one in the message with the largest `v'`. If
     several messages share that largest `v'`, take the one among them with
     the largest `n`. The chosen log is adopted **whole**. Logs are never
     combined.
  2. `op_number :=` the op-number of the topmost entry in the new log.
  3. `commit_number :=` the largest `k` among the messages.
  4. `view_number := w`; `status := normal`; `last_normal_view := w`.
  5. Send START-VIEW `w, log, op_number, commit_number` to the other
     replicas.
  6. Start accepting client requests. Execute, in order, any committed
     operations not yet executed here. Update `client_table` and send the
     replies to the clients.

The view change protocol selects the log from the most recent previously
active view, ignoring logs from earlier views. This is how it resolves two
operations that were given the same op-number [VRR §4.2].

### 6.4 START-VIEW (other replicas) [VRR §4.2 step 5]

On START-VIEW `w, l, n, k`:

- Accept it only if `w > view_number`, or `w = view_number` and `status` is
  `view-change`. Otherwise drop it **(refinement: a duplicate or late
  START-VIEW for a view the replica is already `normal` in would undo PREPAREs
  it has accepted since; the paper's filtering of duplicates, VRR §4.2, rules
  this out)**.
- `log := l`; `op_number := n`; `view_number := w`; `status := normal`;
  `last_normal_view := w`; update `client_table`.
- If the log has uncommitted operations (op-numbers above `k`), send
  PREPARE-OK `w, n, i` to the primary. By §5.4 this one message covers every
  uncommitted operation up to `n`.
- Execute, in order, the committed operations up to `k` that it has not
  executed before. Advance `commit_number` and update `client_table`.

Replacing the log never changes an executed operation: an executed operation
is committed, and the correctness condition above puts it in the same
position in the new log.

### 6.5 Client table across a view change (refinement)

The paper has every replica update its `client_table` when it prepares a
request (§5.3), executes one (§5.4, §5.5) or installs a new view (§6.3,
§6.4). The table must agree with the replica's log. Otherwise a new primary
could execute a re-sent request a second time. After installing a new log,
the table records, for each client, the latest request in the log, and the
result for each request that has executed.

### 6.6 Failed view changes [VRR §4.2]

A view change may not succeed, for example because the new primary fails. The
replicas then start a further view change, with yet another primary.

---

## 7. State Transfer [VRR §5.2, §4.1]

A replica that has fallen behind, but has not crashed, uses state transfer to
catch up. There are two cases:

1. **Missing requests in its current view.** It only needs the requests after
   its `op_number`.
2. **It has heard about a later view `w`.** It needs the requests after its
   latest committed request, because requests after that may have been
   reordered by the view change. The paper has it set
   `op_number := commit_number` and remove all entries after that from its
   log at once. **(correction)** Instead it moves to view `w` with `status`
   `view-change`, leaving `last_normal_view`, its log and `op_number` as they
   are, and asks for the requests after its `commit_number`. It replaces the
   entries after `commit_number` only when the NEW-STATE arrives, and only
   then becomes `normal` in `w`. Being in view `w` is what lets its
   GET-STATE be answered, below.

   *Why.* With the paper's rule a replica can shorten its log while that
   log may still be chosen in a view change, which loses a committed
   operation. With `n = 5` and replicas A–E:
   1. In view `w0` with primary A, op `e` is prepared by A, B and D, and A
      commits it.
   2. A view change to `w > w0` succeeds through a quorum that includes D,
      so START-VIEW for `w` carries `e`. A, C and E do not receive it.
   3. B, still `normal` in `w0`, receives a PREPARE for `w`. It truncates
      its log to its `commit_number`, which is before `e`, and moves to `w`.
   4. B, C and E time out and run a view change to `w + 1` without A or D.
      None of the three has `e` in its log any more, so view `w + 1` starts
      without it, although A committed it.

   Keeping the log until NEW-STATE arrives keeps B's DO-VIEW-CHANGE truthful
   about what B accepted in `w0`. Remaining in `view-change` keeps B from
   taking part in `w` with a log that `w` did not give it.

The replica then sends GET-STATE `v, n', i` to one of the other replicas.
Here `v` is its `view_number`, and `n'` is its `op_number` in case 1 and its
`commit_number` in case 2.

A replica answers a GET-STATE only if its `status` is `normal` and it is in
view `v`. It sends NEW-STATE `v, l, n, k`, where `l` is its log after `n'`,
`n` its `op_number` and `k` its `commit_number`.

On NEW-STATE `v, l, n, k`, if the receiver is still in view `v` **(refinement)**:

- In case 1, if its `op_number` is still `n'` and its `status` is `normal`, it
  appends `l` to its log and sets `op_number := n`.
- In case 2, if its `commit_number` is still `n'` and its `status` is
  `view-change`, it replaces the entries after `n'` with `l`, sets
  `op_number := n`, `last_normal_view := v` and `status := normal`.

In both cases it then updates `client_table` and executes committed
operations up to `k` as in §5.5. **(correction)** It then sends PREPARE-OK
`v, n, i` to the primary of view `v`, as replicas do after START-VIEW (§6.4).
The paper sends nothing here. *Why:* if exactly `f + 1` replicas are up, the
primary needs a PREPARE-OK from every backup among them. A backup that
caught up by state transfer would otherwise never acknowledge the operations
it received, and unless more requests arrive the primary could never commit
them. State transfer never moves `view_number` or `commit_number` backwards.

---

## 8. Recovery [VRR §4.3]

A replica that recovers after a crash **must not** take part in request
processing or view changes until it has a state at least as recent as when it
failed. Otherwise it might forget that it prepared an operation. That
operation could then be known to fewer than a quorum even though it
committed, and be lost in a view change [VRR §4.3].

**(correction)** A replica writes its state to disk before it sends any
message, and after a crash it reloads that state and carries on. The state
written is `view_number`, `status`, `log` (so `op_number`),
`commit_number`, `last_normal_view`, and whether it has sent DO-VIEW-CHANGE
in its view. It writes them in one atomic write: after a crash the disk
holds all of what the replica last wrote or none of it, never its log from
one step and the rest from another. `commit_number` must be durable too. A primary that came back
with a lower one could stall: backups do not acknowledge, after START-VIEW,
operations it marked committed (§6.4), so the primary could not commit them
again. The `client_table` and the service state are rebuilt from the
log. A replica that restarts this way has not forgotten anything it did
before the crash, so it needs no recovery protocol [VRR §4.3]. The
`recovering` status and the RECOVERY and RECOVERY-RESPONSE messages are not
used.

A replica whose disk is lost cannot rejoin under its old identity: a blank
replacement is the diskless case above. Replacing it needs reconfiguration
[VRR §7], which this document does not cover.

The paper rejects writing to disk in normal operation because of its cost,
and instead recovers a replica from the others without disk, as follows
[VRR §4.3]:

1. When a node comes back up after a crash, it sets `status := recovering`.
   It sends RECOVERY `i, x` to all other replicas, where `x` is a fresh nonce.
2. Replica `j` answers a RECOVERY only when its `status` is `normal`. It
   sends RECOVERY-RESPONSE `v, x, l, n, k, j`, where `v` is its view-number and
   `x` is the nonce from the RECOVERY message. If `j` is the primary of its
   view, `l`, `n` and `k` are its log, op-number and commit-number. Otherwise
   they are nil.
3. The recovering replica waits for at least `f + 1` RECOVERY-RESPONSEs from
   different replicas, all with its nonce `x`. They must include one from the
   primary of the latest view it learns of in those messages. It then takes
   its state from that primary, sets `status := normal`, and the recovery is
   complete.

*Why it is replaced.* The messages a replica sent before it crashed stay in
the network and still count, but the replica forgets them and may recover
into an earlier view. With `n = 3` and replicas R0–R2, in view 0 with primary
R0:

1. R1 times out and sends START-VIEW-CHANGE for view 1, then crashes and
   recovers into view 0 from R0 and R2.
2. R2 times out and, with R1's old START-VIEW-CHANGE, sends DO-VIEW-CHANGE for
   view 1 with its empty log. It crashes and recovers into view 0 from R0 and
   R1.
3. R0 prepares an operation `a`, R2 acknowledges it, and R0 commits it.
4. R1 times out again and sends its own DO-VIEW-CHANGE for view 1. As primary
   of view 1 it starts the view from that and R2's old DO-VIEW-CHANGE, two
   empty logs.
5. R1 prepares `b` and R2 acknowledges it, so R1 commits `b` at the position
   where R0 committed `a`.

No more than `f` replicas are ever recovering at once. Production
implementations of VR, such as TigerBeetle, write the log and view state to
disk before they acknowledge or take part in a view change.

*Why the write is atomic.* A replica that writes its log and the rest of its
state separately can crash between the two writes. It then restarts with a
log from one view and a view-number from an earlier one. With `n = 3`, in
view 0 with primary R0:

1. R0 prepares `a` as op 1 of view 0.
2. R1 and R2 move to view 1 and send DO-VIEW-CHANGE with empty logs, and R1,
   the primary of view 1, starts it with an empty log.
3. R0 installs the START-VIEW: it writes the empty log, and crashes before it
   writes its view. It restarts as the primary of view 0, normal, with an
   empty log.
4. R0 prepares `b` as op 1 of view 0.

There are now two PREPAREs for op 1 of view 0, with different requests,
which breaks S4 (§9.2), on which the safety argument rests [VRR §8.1]: the
backups' PREPARE-OKs for one count toward committing the other.

### 8.1 Client recovery [VRR §4.5]

A client that crashes and recovers must start with a request number larger
than any it used before. It fetches its latest request number from the
replicas and adds 2. Adding 2 keeps the next request number unique even if a
request it sent before failing is still in transit.

---

## 9. Correctness Properties

These properties are stated as predicates over the states of replicas and
clients, and over runs. A **run** is any sequence of steps the system model
(§1) permits: any interleaving of replicas and clients, with messages lost,
delayed, reordered or duplicated, and with replicas crashing and recovering.

Notation: `r.x` is variable `x` at replica `r`. The **committed prefix** of
`r` is `r.log[1 .. r.commit_number]`. "Op `n` is committed in view `w`" means
some replica executed op `n` while in view `w`.

### 9.1 Per-replica properties

Checked after every step:

- **I1–I6** (§3.1).
- **M1** `view_number` never decreases, across crashes too (§8).
- **M2** `commit_number` never decreases, across crashes too (§8), and
  executed operations are never undone.
- **M3** While a replica stays `normal` in one view, its log only grows: each
  step extends the previous log.

### 9.2 Safety properties of the group

- **S1 Agreement.** At every point in every run, for any two replicas, one's
  committed prefix is a prefix of the other's. All replicas execute the same
  operations in the same order.
- **S2 Survival of committed operations.** If op `n` is committed in view `w`
  with request `m`, then every replica that is `normal` in any view
  `w' > w` has `m` at position `n` of its log. Every committed operation
  survives into all later views in its assigned position [VRR §8.1]. (In view
  `w` itself, a backup may be normal and still lack op `n`. It gets it
  through PREPAREs or state transfer.)
- **S3 Quorum.** When op `n` is committed in view `w`, at least `f + 1`
  different replicas have that request at position `n` of their logs.
- **S4 One history per view.** Only `primary(w)` assigns op-numbers in view
  `w`, and it starts view `w` at most once. So all START-VIEW messages for `w`
  carry the same log, and any two entries with the same viewstamp are equal.
- **S5 At-most-once execution.** For each client `c` and request number `s`,
  no replica executes request `(c, s)` more than once, across re-sends and
  view changes.
- **S6 Validity.** Every executed operation came from some client's REQUEST.
- **S7 Linearizability.** Every REPLY a client receives carries the result of
  its operation at that operation's position in the agreed order (S1). The
  history of requests and replies is linearizable with respect to the
  service's sequential behaviour.
- **S8 Recovery.** A replica that restarts after a crash has the state it had
  when it failed (§8). (The
  paper's diskless recovery aims at a state at least as recent [VRR §8.2],
  and does not achieve it.)

### 9.3 Liveness properties [VRR §8.1, §8.2]

These hold when timeouts are set well enough that view changes do not happen
needlessly. They are not guaranteed in a network that is asynchronous forever.

- **L1 Progress.** If at least `f + 1` non-failed replicas, including the
  current primary, can communicate, client requests are executed.
- **L2 View change.** If the primary fails and at least `f + 1` replicas can
  communicate, they eventually move to a view whose primary is among them, and
  that view starts.
- **L3 Catch-up.** A replica that can communicate with a quorum eventually
  reaches that quorum's commit-number.
- **L4 Recovery.** A replica that restarts and can communicate with a quorum
  in a started view eventually catches up with it (L3).

---

## 10. Service Requirements [VRR §2.3, §3, §4.4]

The protocol is independent of the service it replicates. The service:

- starts in the same initial state at every replica;
- executes operations deterministically, through an **up-call** made only for
  committed operations, in op-number order, exactly once each per replica
  (I3);
- returns a result for each operation, which the primary sends to the client
  in its REPLY.

A service with non-deterministic operations, such as reading the clock, must
have the primary predict the value and include it in the request recorded in
the log, so that every replica executes with the same value [VRR §4.4].
