# Vsr

**Viewstamped Replication for Elixir**

A distributed consensus system implementing the Viewstamped Replication (VSR) protocol, providing fault-tolerant state machine replication with automatic failure recovery.

## Features

✅ **Core VSR Protocol**
- Primary-backup replication with view changes
- Automatic primary failure detection and recovery
- Log-based operation ordering and consistency
- Quorum-based consensus decisions

✅ **Implemented Components**
- Sequential operation validation with gap detection
- COMMIT as the primary's heartbeat, for failure detection
- Client proxy (`Vsr.Client`): one outstanding request, re-sent to every replica on timeout; a restarted client recovers its request number from `f + 1` replicas
- Automatic view change triggering on primary timeout
- Memory management (cleanup of committed operation metadata)
- Pluggable state machines, log storage, and communication layers

✅ **Observability**
- Comprehensive telemetry instrumentation following Erlang/Elixir conventions
- Leadership span tracking (when nodes are primary/leader)
- Protocol event tracking (prepare, commit, view changes)
- State machine operation spans with duration metrics
- Timer and heartbeat event tracking
- See [TELEMETRY_EVENTS.md](TELEMETRY_EVENTS.md) for complete event documentation

## Current Limitations

⚠️ **No Reconfiguration Support**: The implementation assumes a static cluster with fixed membership. Dynamic addition or removal of replicas (reconfiguration protocol from the VSR paper) is not currently supported.

- **Limitation**: Cluster size and membership must be determined at startup and cannot be changed during operation. `VsrServer.set_cluster/4` sets the cluster of a server started without one, once; setting it again crashes the server
- **Workaround**: Plan cluster capacity ahead of time to accommodate expected load
- **Future Work**: Implement the reconfiguration protocol described in "Viewstamped Replication Revisited"

## Installation

If [available in Hex](https://hex.pm/docs/publish), the package can be installed
by adding `vsr` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:vsr, "~> 0.1.0"}
  ]
end
```

## Usage

```elixir
# Start a VSR replica with a key-value state machine
{:ok, replica} = Vsr.start_link(
  log: [],
  state_machine: VsrKv,
  cluster_size: 3
)

# Perform operations
VsrKv.put(replica, "key", "value")
result = VsrKv.get(replica, "key")  # Returns "value"
```

## Testing

### Unit Tests

```bash
mix test
```

**Test Status**: 113/113 tests passing

### Jepsen Maelstrom Testing

VSR includes integration with [Jepsen Maelstrom](https://github.com/jepsen-io/maelstrom), a workbench for learning distributed systems by writing your own implementations and testing them against fault injection.

#### Download Maelstrom

1. Download the latest Maelstrom release:
   ```bash
   wget https://github.com/jepsen-io/maelstrom/releases/download/v0.2.3/maelstrom.tar.bz2
   tar -xjf maelstrom.tar.bz2
   ```

2. Or use the provided script to download and extract:
   ```bash
   curl -L https://github.com/jepsen-io/maelstrom/releases/download/v0.2.3/maelstrom.tar.bz2 | tar -xj
   ```

#### Run Maelstrom Tests

The repository includes a convenience script for running linearizable key-value tests:

```bash
./maelstrom-kv
```

This runs the `lin-kv` workload which tests:
- Linearizable key-value operations (read, write, cas)
- Fault tolerance with network partitions
- Consistency under concurrent operations

#### Manual Maelstrom Testing

You can also run Maelstrom tests manually:

```bash
cd maelstrom
java -jar maelstrom.jar test \
  -w lin-kv \
  --bin ../run-vsr-node \
  --node-count 3 \
  --time-limit 10 \
  --concurrency 6
```

**Workload Options:**
- `lin-kv` - Linearizable key-value store (read, write, cas operations)
- `--node-count` - Number of VSR replicas to run
- `--time-limit` - Duration of test in seconds
- `--concurrency` - Number of concurrent client operations

#### Interpreting Results

After a test run, check:

1. **Test results**: Maelstrom will report if linearizability was maintained
2. **Logs**: Found in `store/lin-kv/latest/`
   - `jepsen.log` - Test runner logs and errors
   - `node-logs/n*.log` - Individual node logs

**Success criteria:**
- All operations must satisfy linearizability
- Minimal network timeouts (some expected during partitions)
- No crashes or protocol violations

## What is proved in Lean

The protocol and the code are checked against Viewstamped Replication
Revisited (Liskov & Cowling, MIT-CSAIL-TR-2012-021). `SPECIFICATION.md`
distills the paper; section numbers below are its own.

### The protocol: `lean/Vrr`

A Lean model of the paper: normal operation (§5), view change (§6), state
transfer (§7) and recovery (§8), for `n = 2f + 1` replicas. The network is
every message ever sent: a step may take any of them, any number of times,
in any order, so it loses, delays, duplicates and reorders messages. Clients
and the client table are not modelled; a request is a value the primary
accepts once.

- **Safety** (`Vrr/Safety.lean`), for every reachable state, with replicas
  crashing and restarting from disk: S1 agreement (no two replicas commit
  different operations at the same op-number), S2 survival (an operation
  committed in a view is in the log of every later view), S3 quorum, S4 one
  history per view, well-formed logs, and monotone commit-numbers.
- **The paper's recovery is unsafe** (`Vrr/Counterexample.lean`): with three
  replicas, the paper's diskless recovery (VRR §4.3) can lose a committed
  operation. The trace takes eleven steps, each one allowed by the paper,
  with no more than `f` replicas recovering at once. The model and the code
  restart from disk instead (§8, correction).
- **The disk write must be atomic** (`Vrr/TornWrite.lean`): if a crash can
  fall between writing a replica's log and writing the rest of its state, an
  eight-step trace gives two different PREPAREs for the same op-number of
  the same view, breaking S4. So a replica writes both in one atomic write
  (`persist/4`).
- **No reachable state is stuck** (`Vrr/Liveness.lean`): from any reachable
  state, any `f + 1` replicas can, on their own, reach a view whose primary
  is among them and commit any new request.
- **Liveness over time** (`Vrr/Temporal.lean`, `Vrr/Fairness.lean`): under
  partial synchrony (from some time on, a set `G` of at least `f + 1`
  replicas acts, timers are accurate, and steps are weakly fair), eventually
  `G` settles in one view whose primary is in `G`, and every operation that
  primary holds is committed at every replica of `G`. Behaviours meeting
  these assumptions exist from every reachable state, so the result is not
  vacuous.

Build it with `lake build` in `lean/`.

### The code: `laws/`

The laws use [Lynx](https://hex.pm/packages/lynx) and run with
`MIX_ENV=lynx mix test`. There are two kinds:

- **Proved for all inputs** (`laws/replica_counters_test.exs`). Lynx
  translates `Vsr.Replica` (the pure protocol core) into Lean, and Lean's
  kernel checks the proofs in `laws/replica_counters/postlude/`. The law
  `step_keeps_counters` covers any replica state and any event that
  `well_formed?/2` accepts. A step either crashes or returns a replica whose
  `op_number` is the length of its log and whose `commit_number` is between
  zero and `op_number` (I1 and I2 of §3.1). There is no bound on the run.
  The law `restore_exact` covers any replica and anything a disk can hold
  after `persist/4`: a restart either crashes or gives back exactly the log
  on disk, an `op_number` equal to its length, and every field of the
  durable state (§8, correction). The law `fresh_counters` covers a replica
  as `VsrServer.init/1` first starts it, with any node id, list of replicas
  and cluster size, and an empty disk: the start either crashes or gives
  consistent counters.

  The precondition takes two facts from the protocol, both consequences of
  S2, which is proved of `Vrr`: the DO-VIEW-CHANGE messages a replica holds
  agree with each other, and a START-VIEW's log covers what the replica has
  committed. A second law, `get_request_number_keeps_counters`, proves the
  same for GET-REQUEST-NUMBER with only consistent counters assumed.

  The same postlude proves that every step refines the model
  (`step_refines`, `laws/replica_counters/postlude/Refine/Main.lean`). Take
  a reachable state of `Vrr` whose replica `p` the code's replica abstracts:
  its view, status, log, commit-number and, in view change, its last normal
  view, together with the votes, PREPARE-OKs and DO-VIEW-CHANGEs it holds,
  each matching a message on the network. Then any event `step/2` handles,
  if the step does not crash, is a sequence of `Vrr`'s steps of `p` that
  ends in a reachable state the new replica abstracts. Every message the
  step sends is on that state's network. The events are each protocol
  message (the model's message on the network), a client's REQUEST and
  GET-REQUEST-NUMBER, and the two timers.

  What the replica must hold of the model's state (`Holds`) is the same
  before and after the step, so it holds after any number of steps if it
  holds at the start. Besides the abstraction it asks that:
  - the client table agrees with the log (SPECIFICATION.md §6.5): each log
    entry's request is at most its client's record;
  - the state machine is the result of executing the committed commands in
    order, from its initial state, and every result in the client table is
    what its request returned at its place in them;
  - the counters are consistent;
  - the replica names the others as the model does. No step changes its
    node id, cluster size or set of replicas.

  A replica as a server first starts it holds of the model's initial state
  (`fresh_holds`, `Refine/Fresh.lean`), given that its configuration names
  the others as the model does. Facts about the model, such as a message's
  commit-number being within its log, come from the model's invariant.

  A step writes to disk once, as its first effect, if it changed the log or
  the durable state (`{:persist, durable, log_write}`). So a disk that held
  the replica before the step holds it after any part of the step's effects
  but none, and holds the replica before the step if none of them ran. A
  replica that restarts from a disk that held a replica, as
  `VsrServer.init/1` restores it, holds of the model's state as that replica
  did (`reboot_holds`, `Refine/Restart.lean`). A restart is thus no step of
  the model, which is its `restart`.

  The replicas compose (`cluster_refines`, `Refine/Cluster.lean`). A cluster
  is a configuration, a replica and a disk for each of the model's
  replicas, and a network of the sends so far. A message stays on the
  network once delivered, so it may be delivered again or never. A run
  starts from fresh replicas, empty disks and an empty network. Each step
  is one of:
  - a replica takes a protocol message addressed to it, a client's request
    or a timer; its write reaches its disk and its sends join the network;
  - a replica takes such an event, crashes after any number of its
    effects, and restarts from its disk;
  - a replica crashes between events, or as a step raises, and restarts
    from its disk.

  Every such run is matched by a reachable state of `Vrr`. So the model's
  Agreement (S1) holds of the code (`cluster_agreement`): the commands of
  any two replicas' committed entries are one a prefix of the other's.

  What the clients see (`cluster_replies`): in every run there is one
  sequence of commands, of which every replica's committed commands are a
  prefix, and every REPLY a client has received carries the result of its
  request at its place in that sequence. That is the result the state
  machine returns for the request after executing, from its initial state,
  every command before it. This covers REPLYs sent when a request commits
  and REPLYs re-sent from the client table for a duplicate request.

  The model's other safety properties hold of the code in the same way
  (`Refine/Safety.lean`). They are stated in terms of what each replica
  shows in its fields: its view, status, last normal view, the commands in
  its log, and its commit-number.
  - S2 Survival (`cluster_survival`): what a replica committed while last
    normal in some view is in the log of every replica normal in a later
    view.
  - S3 Quorum (`cluster_quorum`): what a replica has committed is in the
    logs of `f + 1` different replicas.
  - S4 One history per view (`cluster_one_history`): any two START-VIEWs on
    the network for a view carry the same commands and commit-number, and
    any two PREPAREs for a view and op-number carry the same command.
  - I2, I6 and duplicate-free logs (`cluster_well_formed`): the
    commit-number is within the log; the last normal view is at most the
    view, and equals it while the replica is normal; no command is in the
    log twice.
  - M1 and M2 (`cluster_monotone`): no step of a run, crashes and restarts
    included, lowers a replica's view or commit-number, and a replica's
    committed commands only grow.

  The code is live in the same sense as the model's `Vrr/Liveness.lean`
  (`cluster_progress`, `Refine/Phases.lean`). Take any run whose client
  requests are for operations `Vsr.LawKv` executes, any `f + 1` replicas
  `G`, and `f ≥ 1`. Then `G` can continue the run on its own: the other
  replicas take no step, no message is lost and nothing restarts. These are
  the code's own steps on its timers and on messages on the network.
  - They reach a view whose primary is in `G`, in which every replica of `G`
    is normal with a log of the same length (`reach_installed`). This is
    the code's counterpart of the model's `reach_synced`.
  - From there, `G` alone commits a REQUEST from a client the primary has no
    record of. The command ends up in the primary's committed commands
    (`commit_request_run`), the counterpart of `synced_extend`.

  No step on such an event crashes (`step_live`, `Refine/Live.lean`). Each
  step the runs take does what the paper says and sends what it should
  (the `take_*` lemmas of `Refine/Did*.lean`): a timeout, a heartbeat,
  START-VIEW-CHANGE, DO-VIEW-CHANGE, START-VIEW, REQUEST, PREPARE and
  PREPARE-OK.

  This is weak liveness: it says such runs exist, not that they happen.
  For them to happen, `VsrServer` must deliver the timer events, and it
  arms its timers by role. A replica that is not a normal primary always
  has its inactivity timer running, and a normal primary its heartbeat
  timer (`install_log/2`, and `reset_primary_inactivity_timer/1` in
  `Vsr.Replica`). That much is read from the server's code, not proved.
- **Checked against the model** (the other law files). Real `VsrServer`
  replicas run under `Vsr.Laws.RefinedServer`, which checks after every
  callback that what the replica did is a sequence of steps of `Vrr`. Lynx
  explores the interleavings of client requests, protocol messages and
  injected faults up to a bound on turns:
  - normal operation with one and three replicas;
  - view changes;
  - restarts from disk;
  - crashes and partitions of any set of replicas;
  - a network that loses, duplicates and reorders messages;
  - client recovery.

  These laws check that the code refines the model. Because the model's
  safety is proved, the code inherits that safety on every run explored.

## Architecture

- `Vsr.Replica` is the protocol: a pure function from a replica and an event
  to the new replica and the effects to carry out (messages, client replies,
  writes to stable storage, timers).
- `VsrServer` is the process that runs a replica and carries out its effects
  through the application's callbacks.
- `Vsr.Client` is the client proxy.

See `SPECIFICATION.md` for the protocol, as the paper describes it, and
`CONFORMANCE.md` for how the code follows it.

Documentation can be generated with [ExDoc](https://github.com/elixir-lang/ex_doc)
and published on [HexDocs](https://hexdocs.pm). Once published, the docs can
be found at <https://hexdocs.pm/vsr>.

