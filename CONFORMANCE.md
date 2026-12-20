# VsrServer Conformance

This document records how `VsrServer` conforms to
[`SPECIFICATION.md`](SPECIFICATION.md). The protocol is `Vsr.Replica`
(`lib/vsr/replica.ex`, with `lib/vsr/message.ex` and `lib/vsr/log_entry.ex`),
a pure function `step/2` from a replica and an event to the new replica and
the effects to carry out: messages to send, client replies, writes to stable
storage, and timers. `VsrServer` (`lib/vsr_server.ex`) is the process around
it, which carries out the effects through the application's callbacks. The
functions named below are in `lib/vsr/replica.ex` unless stated otherwise. Section numbers match the
specification's: §6.3 here describes the implementation of §6.3 there.

**The specification is authoritative.** Where the code differs from it, the
code is faulty, even if the difference was deliberate or looks harmless. The
only exceptions are the substitutions listed in §0.2.

Line numbers refer to commit `33d3e0e`, before the split into `Vsr.Replica`
and `VsrServer`, and are approximate (`~`).

## 0. Conventions

### 0.1 Status legend

| Status | Meaning |
|---|---|
| **Conforms** | Read against the spec and found to follow it. Not yet verified. |
| **Fault (suspected)** | Found by reading the code. Not yet confirmed by a failing test or model check. Each should be confirmed before it is fixed. |
| **Fault (deviation)** | The code intentionally does something the spec does not describe. Certain. |
| **Missing** | The spec requires it; the code has nothing for it. |
| **Substitution** | Allowed by §0.2. |
| **Verified** | Holds, according to a passing Lynx law or test (named). |
| **Bounded** | Holds in every run within the bounds of the laws of §9, which are exhaustive only within those bounds. |
| **Fixed** | Was a fault, confirmed by a Lynx counterexample, and corrected. The law that found it now passes (named). |
| **Corrected** | Was a fault found by reading the code, and rewritten to follow the spec without a counterexample first. The refinement check of the laws (§9) now covers it wherever the bounded runs reach it. |

Every fault has an identifier `F<n>`. §11 lists them all.

### 0.2 Permitted substitutions

These stand in for the **environment** the protocol runs in. They never change
how a replica responds to a protocol message.

| Substitution | Allowed form | Condition |
|---|---|---|
| Durability | In-memory log (tests, model checking) or on-disk log (DETS) | If durability replaces the recovery protocol (spec §8), it must cover all the state spec §8 requires, not only the log. |
| Transport | Erlang messages, Maelstrom JSON, or a network model (`send_vsr/3`) | Must not alter messages. The protocol must stay safe if the transport loses, duplicates or reorders them. |
| Clocks and timers | Real timers, or timeouts injected by a test harness or model-checker nemesis | Timing affects liveness only. |
| Instrumentation | Telemetry and logging, which may be compiled out (e.g. in a Lynx build) | Must not affect protocol state. |
| Configuration bootstrap | `set_cluster/4`, `set_log/2` and the `:uninitialized` status | A server without its cluster and its log is not yet a replica. It sends and acts on no protocol message. Once it has both, each set once, it starts from its disk: in the initial state of spec §3 from an empty disk, as `Vsr.Laws.ReplicaProperties.reboot/5` restores it otherwise (F32). |
| Node identifiers | Arbitrary terms, sorted by `:erlang.term_to_binary/1` (spec §2) | Every replica computes the same order. |

---

## 1. System Model

| Requirement | Status | Notes |
|---|---|---|
| Crash failures only | Conforms | |
| Safe under loss, duplication, reordering | Conforms | The handlers unsafe under duplication or late delivery are fixed or corrected (F2, F3, F10). |
| Quorum size `K - f` | Conforms | `count > div(cluster_size, 2)` equals `K - f` for every `K`. |

## 2. Configuration and Primary Selection

| Requirement | Status | Notes |
|---|---|---|
| `primary(v) = configuration[v mod n]` over a shared sorted order | Substitution | `Vsr.Configuration.primary/2`, used by replicas and `Vsr.Client` alike, sorts the node ids in Erlang term order. Under Lynx, node ids must not be pids, because Lynx does not allow ordering pids. |

## 3. Replica State

| Variable | Status | Notes |
|---|---|---|
| `view_number`, `op_number`, `commit_number`, `log`, `client_table`, `last_normal_view` | Conforms | Fields of the same names of `Vsr.Replica`. `log` is the list of entries numbered `1..op_number`; the application's log callbacks are the stable storage behind it. |
| `status` | Conforms | `:normal`, `:view_change`, plus `:uninitialized` (Substitution). `recovering` is unused once state is durable (SPECIFICATION.md §8). |
| Log entries with viewstamp | Conforms | `Vsr.LogEntry` records `view`, `op_number` and the REQUEST: `operation`, `client_id`, `request_number`. |
| `prepare_oks` as sets of replicas | **Corrected** | `prepare_oks` maps each backup to the largest op-number it acknowledged in the current view; the backups that prepared op `n` are those mapped to `n` or more (F2). |
| `start_view_changes` as sets of replicas | Conforms | `start_view_changes`, the other replicas heard from in the current view. |
| `do_view_changes` one per sender | **Fixed** | `do_view_changes`, keyed by sender; the primary's own is counted once (F1). |
| Whether DO-VIEW-CHANGE was sent (§6.2, §8) | Conforms | `do_view_change_sent`, durable. |
| Invariants I1–I6 (§3.1) | Bounded | Checked at every step by the laws (§9). |

## 4. Messages

| Message | Status | Notes |
|---|---|---|
| REQUEST | **Corrected** | `Request`: `operation`, `client_id`, `request_number`, all required (F15, F20). |
| PREPARE | Conforms | `v, m, n, k`, with the REQUEST `m` as its three fields. |
| PREPARE-OK, COMMIT, START-VIEW-CHANGE, DO-VIEW-CHANGE, START-VIEW, GET-STATE | Conforms | |
| REPLY | **Corrected** | `Reply`: `view`, `request_number`, `result`, sent through `send_reply/3` to the client id (F17). |
| NEW-STATE | Conforms | `NewState`: `v, l, n, k`, and the sender (F19 corrected). |
| RECOVERY, RECOVERY-RESPONSE | Not required | Unused once state is durable (SPECIFICATION.md §8). |
| (extra) `Heartbeat`, `StartViewChangeAck`, `ViewChangeOk` | **Corrected** | Removed (F18, F20). |
| (extra) `GetRequestNumber`, `RequestNumber` | Conforms | The exchange by which a restarted client fetches its latest request number (§8.1). The paper does not define its messages. |

## 5. Normal Operation

### 5.1 Which messages a replica processes

| Rule | Status | Notes |
|---|---|---|
| Process only while `normal` | **Corrected** | `normal_message_view/2`, for PREPARE, PREPARE-OK and COMMIT (F12). |
| Drop messages from older views | Conforms | |
| Higher view → state transfer first | **Corrected** | `start_state_transfer/3` (§7 case 2), for PREPARE, PREPARE-OK and COMMIT (F5). |

### 5.2 Client request

| Rule | Status | Notes |
|---|---|---|
| Backups ignore requests | **Corrected** | `request_impl/2` processes a REQUEST only as a normal primary (F13). |
| Drop older request numbers | Conforms | `request_impl/2`. |
| Re-send the reply for an executed request | **Corrected** | `request_impl/2` re-sends the recorded REPLY: the recorded request number with its recorded result (F31). |
| Drop a duplicate of an unexecuted request | **Corrected** | The client table records `{request_number, :pending}`; a duplicate is dropped (F14). |
| Every request has `c, s` | **Corrected** | Required fields of `Request` (F15). |
| No reply unless processed | **Corrected** | There are no error replies; a request that cannot commit gets no REPLY, and the client keeps re-sending (F16). |
| Append, update client table, send PREPARE | Conforms | `process_new_request/2`. |

### 5.3 PREPARE

| Rule | Status | Notes |
|---|---|---|
| In op-number order; wait or state-transfer on a gap | **Corrected** | A gap sends GET-STATE for the requests after `op_number` (§7 case 1) (F23). |
| Duplicate → change nothing, may re-ack | Conforms | Dropped without a re-ack, which the spec allows. |
| Never overwrite an entry | **Corrected** | Only the next entry is appended (F6). |
| Apply `k` from PREPARE | **Corrected** | `apply_commit_number/2` (F24). |
| Backups update `client_table` | **Corrected** | `append_log_entry/2` records every appended request (F8). |

### 5.4 PREPARE-OK

| Rule | Status | Notes |
|---|---|---|
| Count distinct replicas | **Corrected** | `commit_prepared/1` commits the largest op prepared by `f` different backups (F2). |
| A PREPARE-OK for `n` covers earlier ops | Conforms | Each backup's largest acknowledged op-number counts for every op up to it. |
| Execute in order, reply | Conforms | `apply_committed_operations`; the primary sends REPLY `v, s, x` (F17 corrected). |

### 5.5 COMMIT

| Rule | Status | Notes |
|---|---|---|
| Never advance `commit_number` past a missing entry | **Corrected** | `apply_commit_number/2` asks for the missing requests instead (§7 case 1) (F7). |
| Backups update `client_table`, no replies | **Corrected** | Every replica records results in its client table; only the primary replies (F8). |

### 5.6 Idle primary

| Rule | Status | Notes |
|---|---|---|
| COMMIT is the heartbeat | **Corrected** | The heartbeat tick sends COMMIT; a COMMIT of the current view resets a backup's inactivity timer (F18). |

### 5.7 Clients

| Rule | Status | Notes |
|---|---|---|
| Client proxy (one outstanding request, increasing numbers, re-send to all, discard duplicates) | **Corrected** | `Vsr.Client` (F21). It queues requests behind the outstanding one, sends to the primary of the view it believes current, re-sends to every replica each `retry_interval`, learns the view from each REPLY, and ignores REPLYs for other request numbers. The test helpers `Vsr.ListKv.request/2` and `Vsr.DurableKv.request/2` run one per request. A Maelstrom node hosts one per Maelstrom client it hears from (`MaelstromKv`, "Client proxies"); REPLYs reach it as `ClientReply` messages. |

## 6. View Change

### 6.1 Starting a view change

| Rule | Status | Notes |
|---|---|---|
| Timer → view change to `view_number + 1` | Conforms | `start_timeout_view_change/1`. |
| `last_normal_view` only updated when leaving `normal` | **Corrected** | `enter_view/2` (F4). |
| A higher-view DO-VIEW-CHANGE starts a view change | **Corrected** | `do_view_change_impl/2` (F25). |

### 6.2 START-VIEW-CHANGE

| Rule | Status | Notes |
|---|---|---|
| Send DO-VIEW-CHANGE after `f` others, once per view | **Fixed** | The quorum was `f + 1` votes, and only a replica whose timer fired sends its own vote to itself. A replica that joined on another's START-VIEW-CHANGE therefore needed `f + 1` others, so with `n = 3` and the primary down the view change stalled. Now `maybe_send_do_view_change/1` counts `f` others, and records the send in the durable `do_view_change_sent`, so it happens once per view even across a restart (F27). |

### 6.3 DO-VIEW-CHANGE

| Rule | Status | Notes |
|---|---|---|
| `f + 1` distinct senders, the primary counted once | **Fixed** | Its own DO-VIEW-CHANGE was stored and also counted as `1 +`, so with `n = 3` it started the view from its own log alone and lost an operation committed and answered in view 0. Now it waits for `f + 1` stored messages, its own among them (F1; `laws/view_change_test.exs`). |
| Choose the log by largest `(v', n)`, adopt it whole | Conforms | From the DO-VIEW-CHANGE messages only, no longer also from the primary's current state. |
| `commit_number :=` max `k` | Conforms | |
| `last_normal_view := v` | **Fixed** | Was left at the old view (F26). |
| Rebuild `client_table` | **Corrected** | `rebuild_client_table/1` (F8). |
| Execute committed ops, send replies | **Fixed** | `commit_number` was set before `apply_committed_operations/2`, which then executed nothing (F26; `laws/view_change_test.exs`). |

### 6.4 START-VIEW

| Rule | Status | Notes |
|---|---|---|
| Accept only `w > view_number`, or `=` while `view-change` | **Fixed** | Accepted `>=` in any status, from any sender (F3). Now also only for a view the replica does not lead. |
| `commit_number :=` max of its own and `k`; execute | **Fixed** | Was overwritten by `k`, backwards in `laws/view_change_test.exs` (an old primary that had executed op 1 accepted `k = 0`), and the newly committed operations were not executed (F3, F26). |
| `last_normal_view := w`, `op_number :=` length of the log | **Fixed** | `last_normal_view` was not set; `op_number` came from the message (F26). |
| Send PREPARE-OK for uncommitted ops | **Fixed** | One PREPARE-OK for the new op-number, which covers the earlier ones (§5.4) (F9). |
| Update `client_table` | **Corrected** | `rebuild_client_table/1` (F8). |

### 6.5 Client table across a view change

| Rule | Status | Notes |
|---|---|---|
| Client table agrees with the log | **Corrected** | Every replica keeps the table. After a new log is installed it keeps the results of executed requests and records, for each client, the latest request in the new log; one whose result the table no longer holds is recorded as not executed (F8, F30). |

### 6.6 Failed view changes

| Rule | Status | Notes |
|---|---|---|
| A stalled view change leads to a further one | **Corrected** | Every replica but a normal primary runs the timer, in `view-change` too, and its expiry starts a view change to the next view (F22). |

## 7. State Transfer

| Rule | Status | Notes |
|---|---|---|
| Case 1 (gap in current view) | **Corrected** | `request_missing_operations/1`, to the primary (F23). |
| Case 2 (later view: move to the view in `view-change`, keep the log until NEW-STATE, then replace what follows `commit_number`; the correction in SPECIFICATION.md §7) | **Corrected** | `start_state_transfer/3` and `new_state_impl/2` (F5). |
| Answer only while `normal` in view `v` | **Corrected** | `get_state_impl/2` (F10). |
| Log suffix only | **Corrected** | The entries after `n'` (F19). |
| PREPARE-OK after installing NEW-STATE (the correction in SPECIFICATION.md §7) | **Corrected** | `install_new_state/3`. |
| Never move `view_number` or `commit_number` backwards | **Corrected** | NEW-STATE is installed only for the current view, and `commit_number` only advances (F10). |

## 8. Recovery

| Rule | Status | Notes |
|---|---|---|
| Durable state before sending (the correction in SPECIFICATION.md §8) | Conforms | `Vsr.Replica.step/2` emits `{:persist, durable_state, log_write}`, with `view_number`, `status`, `last_normal_view`, `commit_number` and `do_view_change_sent`, and the step's change to the log (`nil`, `{:append, entries}` or `{:replace, entries}`), as the first of its effects, before every message and client reply, in any step that changed either. It is the step's only write, of the state the step ends in, so a crash part way through a step's effects leaves the disk as before the step or as after it, and a restart loses nothing. `VsrServer` carries it out with the one callback `persist/4`, which must write both atomically, skipping a write that changes nothing on disk. `load_state/1` restores the durable state at start, `op_number` comes from the log, and the client table is rebuilt from the log, and the committed operations are replayed into the state machine. `Vsr.LawKv` keeps both as one value, and Maelstrom as one DETS object (`<node>_state.dets`). `laws/restart_test.exs` checks that a restart changes nothing the model sees, and the law `restore_exact` (`laws/replica_counters_test.exs`) proves in Lean that `restore/3` gives back the log and every durable field on disk, for every replica and disk content; `test/atomic_write_test.exs` that a step's log change goes out in the one persist effect, before any message. |
| Diskless recovery protocol (the paper's, replaced) | Not required | Unsafe as written: SPECIFICATION.md §8. Not implemented, which is now correct. |

### 8.1 Client recovery

| Rule | Status | Notes |
|---|---|---|
| Restart with request number `latest + 2` | **Corrected** | A `Vsr.Client` given a fixed `:client_id` recovers before its first request (F28). It sends `GetRequestNumber` to every replica until `f + 1` different replicas answer with `RequestNumber`, the latest request number in their client tables (0 if none), and numbers its next request the largest answer plus 2. Any replica answers, in any status. The paper says only that the client fetches the number from the replicas; asking `f + 1` makes the answer at least the number of every committed request, since a committed request is in the log and client table of `f + 1` replicas and is never removed from either. A client whose id is its pid, the default, is a new client after a restart and skips recovery; so do a Maelstrom node's proxies, whose ids include the node's incarnation. |

## 9. Correctness Properties

The laws in `laws/` run with `MIX_ENV=lynx mix test`. Each explores every
interleaving of the messages, timers and client calls of a bounded run, and
all pass:

| Law | Bound |
|---|---|
| `single_replica_test.exs` | One replica, two clients, two requests each (writes, reads, re-sends). |
| `three_replicas_test.exs` `normal_operation` | Three replicas, one client, two requests. |
| `three_replicas_test.exs` `two_clients` | Three replicas, two clients, one request each. |
| `view_change_test.exs` | Three replicas; two turns, each a write (to `:r0` or `:r1`, the primaries of views 0 and 1) or the timeout of any replica. |
| `restart_test.exs` | Three replicas; two turns, each a write (to `:r0` or `:r1`), a backup's timeout, or the crash and restart of any replica. |
| `lossy_network_test.exs` `lossy_normal_operation` | Three replicas; three turns, each a write to the primary or a network fault at any replica: the next message it receives is lost, duplicated, or delayed past the one after it. |
| `lossy_network_test.exs` `lossy_view_change` | Three replicas; two turns, each a network fault or the timeout of any replica. |
| `client_recovery_test.exs` | Three replicas, one client; four turns, each a write or, once, a client restart that recovers its request number from any two replicas. |
| `crashes_test.exs` `crashes` | Three replicas; two turns, each a write (to `:r0` or `:r1`), the timeout of any replica, or a crash or recovery of any set of replicas at once. A crashed replica loses every message, timeout and request until it recovers from its disk. |
| `crashes_test.exs` `partitions` | Three replicas; two turns, each a write (to `:r0` or `:r1`), the timeout of any replica, or the isolation or healing of any set of replicas at once. An isolated replica loses every VSR message until it is healed. |

**What they check.**
- I1–I5 at every step.
- S1 agreement and S7 linearizable replies at the end of every run. S5 at-most-once execution too, in the laws without view changes.
- **Refinement**, at every step: each callback of every replica is a sequence of steps of the Lean model `Vrr` (`lean/Vrr/Model.lean`), whose safety (S1–S4) and liveness are proved there.
  - A restart must change nothing the model sees, which is the model's `restart`.
  - `Vsr.Laws.Refinement` transcribes the model's actions into Elixir, and `Vsr.Laws.RefinedServer` applies the check to each callback.
  - The check maps server states and messages to the model's. A run in which some step is not a model step fails, with that step as the exit reason.
- Deliberately breaking the server confirms the check catches faults.
  - With `do_view_change_sent` dropped from the durable fields, `restart_test.exs` fails: a replica that sent DO-VIEW-CHANGE restarts and comes back without the flag.
  - With the re-sent REPLY for an executed request removed, `single_replica_test.exs` fails: the re-sent REQUEST is appended again, which no model step does.
  - With the gap check of PREPARE removed, `lossy_network_test.exs` fails, and the laws on an in-order network all pass: a backup that lost PREPARE 1 appends PREPARE 2 as its first entry.
  - With replicas answering `GetRequestNumber` with 0, `client_recovery_test.exs` fails: the restarted client reuses request number 2 and gets the recorded REPLY of a different write.
- The law clients play the client proxy themselves, not `Vsr.Client`: a Lynx client receives nothing but replies to its calls. `Vsr.LawKv.request/3` calls a replica, which sends the REQUEST to itself and answers the call when it, as primary, sends the REPLY. A write sent to a replica that is not the primary is ignored, as the spec has it, and the client gives up on it.

**Limits.**
- The bounds are small. Three turns of the view-change nemesis exhaust the 14 GB the check is given, so longer runs are unexplored.
- Lynx delivers messages between two processes in order and loses none. `lossy_network_test.exs` and `crashes_test.exs` add loss, duplication, reordering, crashes and partitions, as `Vsr.Laws.RefinedServer` ("Network faults") describes; there a backup that loses a PREPARE falls behind and catches up by state transfer (§7).
  - A fault turn may hit any set of replicas at once, so several replicas crash, or lose messages, in one turn. The one exception is `lossy_normal_operation`, whose three turns fit in memory only with one replica per fault.
  - Crashes and partitions last until they are undone, so any number of messages in a row are lost. Two turns is the bound: a three-turn crash law, which would crash, recover and carry on, exhausted the machine's memory.
  - Within two turns a fault can meet at most one write or view change; longer runs that combine them are beyond these bounds.
- Lynx appears to deliver the messages a replica receives in the order they were sent, so a backup a client asks for its request number has already handled every PREPARE the primary sent before. The laws therefore never see a lagging backup answer, and asking a single replica instead of `f + 1` passes them. The `f + 1` rule rests on the argument in §8.1.
- The refinement is to a transcription of the model: the Elixir of `Vsr.Laws.Refinement` is checked against `lean/Vrr/Model.lean` by reading, not by proof.
- Apart from these bounded checks, `step_refines` (`laws/replica_counters/postlude/Refine/Main.lean`) proves in Lean, against `lean/Vrr/Model.lean` itself and for every input, that `Vsr.Replica.step/2` refines the model from every reachable state. What the replica must hold of the model's state (`Holds`) is the same after the step as before it. Besides the abstraction, `Holds` asks that the client table agree with the log (§6.5; working this out found F30), that the counters be consistent, and that the replica name its peers as the model does. `fresh_holds` (`Refine/Fresh.lean`) proves `Holds` of a replica as a server first starts it, against the model's initial state, given a configuration that names the peers as the model does. `reboot_holds` (`Refine/Restart.lean`) proves that a replica restored from a disk that held a replica, as `VsrServer.init/1` restores it, holds of the model's state as that one did, so a restart is the model's `restart` (§8). `step_refines` also proves that a step's one write keeps a disk holding the replica, after any part of its effects. `cluster_refines` (`Refine/Cluster.lean`) composes the replicas: every run of a cluster of fresh replicas with empty disks, over a network that may duplicate, reorder or drop messages, in which any replica may crash between events or after any number of a step's effects and restart from its disk, is matched by a reachable state of the model. `cluster_agreement` carries S1 over to the code. `Holds` also asks that the state machine be the result of executing the committed commands in order, and that each result in the client table be what its request returned at its place in them. With it, `cluster_replies` proves that in every run every REPLY a client has received carries the result of its request at its place in one sequence of commands, of which every replica's committed commands are a prefix. `Refine/Safety.lean` carries the rest of §9 over the same way, in terms of each replica's fields and the messages on the network: S2 (`cluster_survival`), S3 (`cluster_quorum`), S4 (`cluster_one_history`), I2 and I6 with duplicate-free logs (`cluster_well_formed`), and M1 and M2 for every step of a run, crashes and restarts included (`cluster_monotone`). The proofs take `VsrServer` to carry out a step's effects in order, its one write first (`test/server_effects_test.exs`), and to start a replica as `reboot/5` does, once it has its cluster and its log (`test/set_cluster_test.exs`; F32).
- The code's liveness is proved in the same sense as the model's (`Vrr/Liveness.lean`), as weak liveness: the needed runs exist. Take any run whose requests are for operations `Vsr.LawKv` executes, and any `f + 1` replicas `G`, with `f ≥ 1`. Then `G` can continue the run on its own, with the others silent, no message lost and no restart (`cluster_progress`, `laws/replica_counters/postlude/Refine/Phases.lean`).
  - `G` reaches a view whose primary is among them, with all of `G` normal in it and logs of one length (`reach_installed`, the counterpart of the model's `reach_synced`).
  - From there, `G` commits a REQUEST from a client the primary has no record of, into the primary's committed commands (`commit_request_run`, the counterpart of `synced_extend`).
  - The steps are the code's own (`take_*`, `Refine/Did*.lean`): timeouts, heartbeats, START-VIEW-CHANGE, DO-VIEW-CHANGE, START-VIEW, REQUEST, PREPARE and PREPARE-OK. None of them crashes (`step_live`, `Refine/Live.lean`).
  - That these runs happen rests on timers and fair delivery. `VsrServer` arms its timers by role, at start (`install_log/2`) and after every step (`reset_primary_inactivity_timer/1`): a replica that is not a normal primary has its inactivity timer running, and a normal primary its heartbeat timer. This is read from the server's code, not proved.

The laws found F1, F3 and F26. The rows marked **Corrected** were rewritten to the spec after that, and pass the same laws.

| Property | Status | At risk from |
|---|---|---|
| I1–I6 | Bounded (laws) | |
| M1 view monotonicity | Bounded (refinement) | |
| M2 commit monotonicity | Bounded (refinement) | |
| M3 append-only within a view | Bounded (refinement) | |
| S1 agreement | Bounded (laws, refinement) | |
| S2 survival of committed operations | Bounded (refinement) | |
| S3 quorum | Bounded (refinement) | |
| S4 one history per view | Bounded (refinement) | |
| S5 at-most-once execution | Bounded (laws without view changes) | |
| S6 validity | Unverified | |
| S7 linearizability | Bounded (laws) | |
| S8 recovery | Bounded (`restart_test.exs`) | |
| L1, L2 liveness | Verified (`replica_counters_test.exs`, `cluster_progress`), as weak liveness, for `f ≥ 1` | That the runs happen rests on `VsrServer` arming its timers, which is read, not proved. |
| L3, L4 liveness | Unverified | |

## 10. Service Requirements

| Requirement | Status | Notes |
|---|---|---|
| Up-call for committed ops, in order, once each | Conforms | `handle_commit/2`. |
| Deterministic service | Application's responsibility | |
| State machine changed only by up-calls | Application's responsibility | The application's own callbacks (`handle_call/3`, `handle_cast/2`, `handle_info/2`, `handle_continue/2`, `code_change/3`) may change its state only in parts `handle_commit/2` neither reads nor changes, such as peer maps, tables and counters. The proofs take the state machine to be the committed operations executed in order. |
| Non-deterministic values predicted by the primary | **Missing** | No mechanism. Applications must avoid non-deterministic operations. |

---

## 11. Fault Register

| ID | Kind | Spec § | Summary |
|---|---|---|---|
| F1 | fixed | 6.3 | New primary counts its own DO-VIEW-CHANGE twice; with `n = 3` can start a view from its own log alone and lose committed operations. |
| F2 | corrected | 5.4 | PREPARE-OKs counted, not deduplicated by sender; duplicates could fake a quorum (`n >= 5`). |
| F3 | fixed | 6.4 | Late or duplicate START-VIEW accepted while `normal`; can truncate the log and move `commit_number` backwards. |
| F4 | corrected | 6.1 | `last_normal_view` overwritten while already in `view-change`. |
| F5 | corrected | 5.1 | Higher-view PREPARE adopted without state transfer. |
| F6 | corrected | 5.3 | Conflicting log entry overwritten in place during normal operation. |
| F7 | corrected | 5.5 | `commit_number` advanced past missing entries, which were never executed. |
| F8 | corrected | 5.3, 6.5 | Backups kept no client table, so it was lost in a view change. |
| F9 | fixed | 6.4 | No PREPARE-OK for uncommitted entries after START-VIEW. |
| F10 | corrected | 7 | GET-STATE answered in any status; NEW-STATE could move state backwards. |
| F11 | corrected | 8 | The paper's recovery protocol is replaced by durable state (SPECIFICATION.md §8, correction), which now covers everything §8 lists, `do_view_change_sent` included. |
| F12 | corrected | 5.1 | PREPARE and COMMIT processed regardless of status. |
| F13 | corrected | 5.2 | Backups forwarded client requests. |
| F14 | corrected | 5.2 | Waiter list for duplicate in-flight requests. |
| F15 | corrected | 5.2 | Requests without client id or request number accepted. |
| F16 | corrected | 5.2 | Error replies (`:not_primary`, `:no_quorum`). |
| F17 | corrected | 4, 5.4 | REPLY lacked view-number and request number. |
| F18 | corrected | 5.6 | Separate Heartbeat message instead of COMMIT. |
| F19 | corrected | 7 | NEW-STATE carried an application snapshot instead of the log suffix. |
| F20 | corrected | 4 | Dead message types and fields. |
| F21 | corrected | 5.7 | No client proxy. |
| F22 | corrected | 6.6 | A stalled view change never retried; the timer was not re-armed outside `normal`. |
| F23 | corrected | 5.3, 7 | No state transfer for gaps in the current view. |
| F24 | corrected | 5.3 | Backup ignored the commit-number in PREPARE. |
| F25 | corrected | 6.1, 6.3 | Higher-view DO-VIEW-CHANGE did not start a view change. |
| F26 | fixed | 6.3, 6.4 | After a view change, committed operations were not executed, `last_normal_view` was not set, and `op_number` came from the message rather than the log. |
| F27 | fixed | 6.2 | A replica that joined a view change on another's START-VIEW-CHANGE did not count itself and needed `f + 1` others; with `n = 3` and the primary down the view change stalled. Found by isolating the unit tests from the live cluster. |
| F28 | corrected | 8.1 | A client could not fetch its latest request number after a restart. |
| F29 | corrected | 8 | The log and the rest of the durable state were written by separate callbacks (`log_append/2`, `log_replace/2`, `persist_state/2`), log first. A crash between them restarted a replica with a later view's log in its earlier view, and a primary could then send two PREPAREs for one op-number (SPECIFICATION.md §8; `lean/Vrr/TornWrite.lean`). Now one atomic write, `persist/4`. Also, Maelstrom's `log_replace/2` left entries past the new log's end on disk. |
| F30 | corrected | 6.5 | After a new log was installed, the client table kept only executed results and the requests after `commit_number`. A client whose committed request had been followed by a pending one the new log lacked lost its record, and a delayed copy of the committed request was then run again. `rebuild_client_table/1` now replays the whole log. |
| F31 | corrected | 4, 5.2 | A REPLY re-sent for a duplicate of an executed request carried the duplicate's request number, not the recorded one. They differ only when they are `==` but not `===` (`2` and `2.0`), and then the REPLY named a request that never ran. Found proving that every REPLY answers its request. |
| F32 | corrected | 3 | `set_cluster/4` reconfigured a running replica, changing its members outside any protocol and setting its status to `normal` mid view change, and `set_log/2` restored a running replica again, executing its committed operations a second time. A replica could also start with a log but no cluster. Now the replica starts once the server has both, each set once; setting either again crashes the server. The paper changes membership only by its reconfiguration protocol, which VSR does not implement. Found checking the server against what the cluster proofs assume of it. |
