# VsrServer Conformance

This document records how `VsrServer` (`lib/vsr_server.ex`, with
`lib/vsr/message.ex` and `lib/vsr/log_entry.ex`) conforms to
[`SPECIFICATION.md`](SPECIFICATION.md). Section numbers match the
specification's: §6.3 here describes the implementation of §6.3 there.

**The specification is authoritative.** Where the code differs from it, the
code is faulty, even if the difference was deliberate or looks harmless. The
only exceptions are the substitutions listed in §0.2.

Line numbers refer to commit `33d3e0e` and are approximate (`~`).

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
| **Fixed** | Was a fault, confirmed by a Lynx counterexample, and corrected. The law that found it now passes (named). |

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
| Configuration bootstrap | `set_cluster/4` and the `:uninitialized` status | An unconfigured server is not yet a replica. It sends and acts on no protocol message. Once configured, it starts in the initial state of spec §3. |
| Node identifiers | Arbitrary terms, sorted by `:erlang.term_to_binary/1` (spec §2) | Every replica computes the same order. |

---

## 1. System Model

| Requirement | Status | Notes |
|---|---|---|
| Crash failures only | Conforms | |
| Safe under loss, duplication, reordering | **Fault (suspected)** | Several handlers are unsafe under duplication or late delivery: F2, F3, F10. |
| Quorum size `K - f` | Conforms | `count > div(cluster_size, 2)` equals `K - f` for every `K`. |

## 2. Configuration and Primary Selection

| Requirement | Status | Notes |
|---|---|---|
| `primary(v) = configuration[v mod n]` over a shared sorted order | Substitution | `primary_for_view/2` (~1782) sorts by `:erlang.term_to_binary/1` (§0.2). Under Lynx, node ids must not be pids, because Lynx does not allow ordering pids. |

## 3. Replica State

| Variable | Status | Notes |
|---|---|---|
| `view_number`, `op_number`, `commit_number`, `log`, `client_table`, `last_normal_view` | Conforms | Struct fields of the same names (~726). |
| `status` | **Fault** | `:normal`, `:view_change`, plus `:uninitialized` (Substitution). There is no `:recovering` (F11). |
| Log entries with viewstamp | Conforms | `Vsr.LogEntry` records `view` and `op_number`. It stores the client's `from` (`sender_id`) rather than the REQUEST with `c, s`. |
| `prepare_oks` as sets of replicas | **Fault (suspected)** | `prepare_ok_count` is a counter (F2). |
| `start_view_changes` as sets of replicas | Conforms | `view_change_votes[v]` is a list deduplicated by sender. |
| `do_view_changes` one per sender | **Fixed** | Deduplicated by sender; the primary's own is counted once (F1). |
| Invariants I1–I6 (§3.1) | Unverified | Lynx targets. |

## 4. Messages

| Message | Status | Notes |
|---|---|---|
| REQUEST | **Fault (deviation)** | `ClientRequest`: `client_id` and `request_id` are optional (F15). Has unused fields `read_only` and `client_key` (F20). |
| PREPARE | Conforms | Also carries `from` (the client) and `leader_id`. |
| PREPARE-OK, COMMIT, START-VIEW-CHANGE, DO-VIEW-CHANGE, START-VIEW, GET-STATE | Conforms | |
| REPLY | **Fault (deviation)** | `send_reply/3` sends only the result, without `v` and `s` (F17). |
| NEW-STATE | **Fault (deviation)** | Carries `state_machine_state` (F19). |
| RECOVERY, RECOVERY-RESPONSE | **Missing** | F11. |
| (extra) `Heartbeat` | **Fault (deviation)** | Not a protocol message (F18). |
| (extra) `StartViewChangeAck`, `ViewChangeOk` | **Fault (deviation)** | Dead definitions (F20). |

## 5. Normal Operation

### 5.1 Which messages a replica processes

| Rule | Status | Notes |
|---|---|---|
| Process only while `normal` | **Fault (suspected)** | `prepare_impl` (~1119) and `commit_impl` (~1261) do not check status (F12). |
| Drop messages from older views | Conforms | |
| Higher view → state transfer first | **Fault (suspected)** | `prepare_impl` (~1143) adopts the view and processes the PREPARE on top of a possibly stale log (F5). |

### 5.2 Client request

| Rule | Status | Notes |
|---|---|---|
| Backups ignore requests | **Fault (deviation)** | Backups forward to the primary (~970, ~985) (F13). |
| Drop older request numbers | Conforms | ~1035. |
| Re-send the reply for an executed request | Conforms | ~1030. |
| Drop a duplicate of an unexecuted request | **Fault (deviation)** | Added to a waiter list (~1040) (F14). |
| Every request has `c, s` | **Fault (deviation)** | Requests without them skip the client table (~1052) (F15). |
| No reply unless processed | **Fault (deviation)** | A primary not `normal` now drops the request (F16, fixed). `{:error, :no_quorum}` remains for a `replicas` list shorter than a majority of `cluster_size`, a misconfiguration (F16). |
| Append, update client table, send PREPARE | Conforms | `process_new_client_request`. |

### 5.3 PREPARE

| Rule | Status | Notes |
|---|---|---|
| In op-number order; wait or state-transfer on a gap | **Fault (suspected)** | A gap is silently ignored (~1230), with no state transfer (F23). |
| Duplicate → change nothing, may re-ack | Conforms | ~1183. |
| Never overwrite an entry | **Fault (suspected)** | Overwrites a conflicting entry in place (~1207) (F6). |
| Apply `k` from PREPARE | **Missing** | The PREPARE's `commit_number` is ignored by the backup (F24). |
| Backups update `client_table` | **Missing** | F8. |

### 5.4 PREPARE-OK

| Rule | Status | Notes |
|---|---|---|
| Count distinct replicas | **Fault (suspected)** | `increment_ok_count` (~1828) counts messages (F2). |
| A PREPARE-OK for `n` covers earlier ops | Conforms (in effect) | Committing `n` commits everything below it: `max(commit_number, op_number)` (~1856). |
| Execute in order, reply | Conforms, except REPLY format (F17) | `apply_committed_operations`. |

### 5.5 COMMIT

| Rule | Status | Notes |
|---|---|---|
| Never advance `commit_number` past a missing entry | **Fault (suspected)** | `commit_impl` (~1272) jumps to `k`. `get_log_entries_range` (~2063) skips missing entries silently (F7). |
| Backups update `client_table`, no replies | Partly | No replies (Conforms); no client table (F8). |

### 5.6 Idle primary

| Rule | Status | Notes |
|---|---|---|
| COMMIT is the heartbeat | **Fault (deviation)** | A separate `Heartbeat` message (~1370, ~2262) (F18). |

### 5.7 Clients

| Rule | Status | Notes |
|---|---|---|
| Client proxy (one outstanding request, increasing numbers, re-send to all, discard duplicates) | **Missing** | `Vsr.ListKv` and the Maelstrom adapter call one server directly (F21). |

## 6. View Change

### 6.1 Starting a view change

| Rule | Status | Notes |
|---|---|---|
| Timer → view change to `view_number + 1` | Conforms | `start_manual_view_change` (~1755). |
| `last_normal_view` only updated when leaving `normal` | **Fault (suspected)** | The START-VIEW-CHANGE path sets it unconditionally (~1437) (F4). |
| A higher-view DO-VIEW-CHANGE starts a view change | **Missing** | Dropped unless already in that view (F25). |

### 6.2 START-VIEW-CHANGE

| Rule | Status | Notes |
|---|---|---|
| Send DO-VIEW-CHANGE after `f` others, once per view | **Fixed** | The quorum was `f + 1` votes, and only a replica whose timer fired sends its own vote to itself. A replica that joined on another's START-VIEW-CHANGE therefore needed `f + 1` others, so with `n = 3` and the primary down the view change stalled. Now `maybe_send_do_view_change/1` counts `f` others, and records the send so it happens once per view (F27). |

### 6.3 DO-VIEW-CHANGE

| Rule | Status | Notes |
|---|---|---|
| `f + 1` distinct senders, the primary counted once | **Fixed** | Its own DO-VIEW-CHANGE was stored and also counted as `1 +`, so with `n = 3` it started the view from its own log alone and lost an operation committed and answered in view 0. Now it waits for `f + 1` stored messages, its own among them (F1; `laws/view_change_test.exs`). |
| Choose the log by largest `(v', n)`, adopt it whole | Conforms | From the DO-VIEW-CHANGE messages only, no longer also from the primary's current state. |
| `commit_number :=` max `k` | Conforms | |
| `last_normal_view := v` | **Fixed** | Was left at the old view (F26). |
| Rebuild `client_table` | **Missing** | F8. |
| Execute committed ops, send replies | **Fixed** | `commit_number` was set before `apply_committed_operations/2`, which then executed nothing (F26; `laws/view_change_test.exs`). |

### 6.4 START-VIEW

| Rule | Status | Notes |
|---|---|---|
| Accept only `w > view_number`, or `=` while `view-change` | **Fixed** | Accepted `>=` in any status, from any sender (F3). Now also only for a view the replica does not lead. |
| `commit_number :=` max of its own and `k`; execute | **Fixed** | Was overwritten by `k`, backwards in `laws/view_change_test.exs` (an old primary that had executed op 1 accepted `k = 0`), and the newly committed operations were not executed (F3, F26). |
| `last_normal_view := w`, `op_number :=` length of the log | **Fixed** | `last_normal_view` was not set; `op_number` came from the message (F26). |
| Send PREPARE-OK for uncommitted ops | **Fixed** | One PREPARE-OK for the new op-number, which covers the earlier ones (§5.4) (F9). |
| Update `client_table` | **Missing** | F8. |

### 6.5 Client table across a view change

| Rule | Status | Notes |
|---|---|---|
| Client table agrees with the log | **Missing** | Only the primary keeps a table. It is not transferred in a view change (F8). |

### 6.6 Failed view changes

| Rule | Status | Notes |
|---|---|---|
| A stalled view change leads to a further one | **Fault (suspected)** | The inactivity timeout acts only in `:normal` (~2286), and nothing re-arms the timer during a view change. A stalled view change never retries (F22). |

## 7. State Transfer

| Rule | Status | Notes |
|---|---|---|
| Case 1 (gap in current view) | **Missing** | F23. |
| Case 2 (later view: move to the view in `view-change`, keep the log until NEW-STATE, then replace what follows `commit_number`; the correction in SPECIFICATION.md §7) | **Missing** | GET-STATE is sent only on a log conflict (~1197). The code does not truncate early, so the paper's bug does not arise, but it does not wait in `view-change` either. |
| Answer only while `normal` in view `v` | **Fault (suspected)** | `get_state_impl` (~1280) answers in any status and any view (F10). |
| Log suffix only | **Fault (deviation)** | Sends a snapshot (F19). |
| PREPARE-OK after installing NEW-STATE (the correction in SPECIFICATION.md §7) | **Missing** | `new_state_impl` (~1339) sends no PREPARE-OK. |
| Never move `view_number` or `commit_number` backwards | **Fault (suspected)** | `new_state_impl` (~1339) accepts `view >= view_number` and overwrites `commit_number` (F10). |

## 8. Recovery

| Rule | Status | Notes |
|---|---|---|
| Durable state before sending (the correction in SPECIFICATION.md §8) | **Partial** | `persist_state/2` is called with `view_number`, `status`, `last_normal_view` and `commit_number` before every message, client replies included; `load_state/1` restores them at start, `op_number` comes from the log, and committed operations are replayed into the state machine. The default callbacks are no-op stubs; Maelstrom keeps the state in a DETS file next to its log (`<node>_state.dets`), so a restarted Maelstrom node carries on from it. Whether DO-VIEW-CHANGE was sent is not tracked or persisted: the code sends it on reaching a quorum of START-VIEW-CHANGEs. |
| Diskless recovery protocol (the paper's, replaced) | Not required | Unsafe as written: SPECIFICATION.md §8. Not implemented, which is now correct. |

### 8.1 Client recovery

| Rule | Status | Notes |
|---|---|---|
| Restart with request number `latest + 2` | **Missing** | Part of F21. |

## 9. Correctness Properties

Nothing in this section has been verified yet. The plan is to state each
property as a Lynx `server_law` and record the law here once it passes.

Bounded laws in `laws/` (run with `MIX_ENV=lynx mix test`) currently pass.
They check I1–I5 at every step, and S1, S5 and S7 at the end of every run.
Each run is three replicas and one client taking two turns, where a turn is a
write, a read, or (in `view_change_test.exs`) firing a backup's view-change
timer. That is exhaustive over interleavings within that bound only, so no
row below is marked verified on their account. `view_change_test.exs` found
F1, F3 and F26.

| Property | Status | At risk from |
|---|---|---|
| I1–I6 | Unverified | F7 (I2, I3) |
| M1 view monotonicity | Unverified | F10 |
| M2 commit monotonicity | Unverified | F3, F10 |
| M3 append-only within a view | Unverified | F3, F6 |
| S1 agreement | Unverified | F1, F5, F6, F7 |
| S2 survival of committed operations | Unverified | F1, F2, F3, F4, F11 |
| S3 quorum | Unverified | F2, F6 |
| S4 one history per view | Unverified | |
| S5 at-most-once execution | Unverified | F8, F15 |
| S6 validity | Unverified | |
| S7 linearizability | Unverified | F17 |
| S8 recovery | Unverified | F11 |
| L1–L4 liveness | Unverified | F9, F22, F23, F25 |

## 10. Service Requirements

| Requirement | Status | Notes |
|---|---|---|
| Up-call for committed ops, in order, once each | Conforms, except F7 | `handle_commit/2`. |
| Deterministic service | Application's responsibility | |
| Non-deterministic values predicted by the primary | **Missing** | No mechanism. Applications must avoid non-deterministic operations. |

---

## 11. Fault Register

| ID | Kind | Spec § | Summary |
|---|---|---|---|
| F1 | fixed | 6.3 | New primary counts its own DO-VIEW-CHANGE twice; with `n = 3` can start a view from its own log alone and lose committed operations. |
| F2 | suspected | 5.4 | PREPARE-OKs counted, not deduplicated by sender; duplicates can fake a quorum (`n >= 5`). |
| F3 | fixed | 6.4 | Late or duplicate START-VIEW accepted while `normal`; can truncate the log and move `commit_number` backwards. |
| F4 | suspected | 6.1 | `last_normal_view` overwritten while already in `view-change`. |
| F5 | suspected | 5.1 | Higher-view PREPARE adopted without state transfer. |
| F6 | suspected | 5.3 | Conflicting log entry overwritten in place during normal operation. |
| F7 | suspected | 5.5 | `commit_number` advanced past missing entries, which are never executed. |
| F8 | missing | 5.3, 6.5 | Backups keep no client table, so it is lost in a view change. |
| F9 | fixed | 6.4 | No PREPARE-OK for uncommitted entries after START-VIEW. |
| F10 | suspected | 7 | GET-STATE answered in any status; NEW-STATE can move state backwards. |
| F11 | missing | 8 | No recovery protocol, and durability covers only the log. |
| F12 | suspected | 5.1 | PREPARE and COMMIT processed regardless of status. |
| F13 | deviation | 5.2 | Backups forward client requests. |
| F14 | deviation | 5.2 | Waiter list for duplicate in-flight requests. |
| F15 | deviation | 5.2 | Requests without client id or request number accepted. |
| F16 | deviation | 5.2 | Error replies. `:not_primary` removed; `:no_quorum` remains for a misconfigured `replicas` list. |
| F17 | deviation | 4, 5.4 | REPLY lacks view-number and request number. |
| F18 | deviation | 5.6 | Separate Heartbeat message instead of COMMIT. |
| F19 | deviation | 7 | NEW-STATE carries an application snapshot. |
| F20 | deviation | 4 | Dead message types and fields. |
| F21 | missing | 5.7, 8.1 | No client proxy. |
| F22 | suspected | 6.6 | Stalled view change never retries; the timer is not re-armed outside `normal`. |
| F23 | missing | 5.3, 7 | No state transfer for gaps in the current view. |
| F24 | missing | 5.3 | Backup ignores the commit-number in PREPARE. |
| F25 | missing | 6.1, 6.3 | Higher-view DO-VIEW-CHANGE does not start a view change. |
| F26 | fixed | 6.3, 6.4 | After a view change, committed operations were not executed, `last_normal_view` was not set, and `op_number` came from the message rather than the log. |
| F27 | fixed | 6.2 | A replica that joined a view change on another's START-VIEW-CHANGE did not count itself and needed `f + 1` others; with `n = 3` and the primary down the view change stalled. Found by isolating the unit tests from the live cluster. |
