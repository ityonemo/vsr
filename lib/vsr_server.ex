defmodule VsrServer do
  @moduledoc """
  GenServer wrapper that implements the VSR (Viewstamped Replication) protocol.

  This module provides a framework for building VSR-enabled services by handling
  all VSR protocol messages while delegating application-specific logic to
  the implementing module.

  ## Overview

  VsrServer implements the core VSR consensus protocol including:
  - Primary-backup replication with automatic failover
  - View changes for fault tolerance
  - Quorum-based consensus decisions
  - Linearizable operation ordering
  - Comprehensive telemetry instrumentation

  ## Architecture

  The protocol itself is `Vsr.Replica`: a pure function from a replica and
  an event (a VSR message, or a timer expiring) to the new replica and the
  effects the event calls for. VsrServer is the process around it. It turns
  messages and timers into events, and carries out the effects in order
  through this module's callbacks: `c:send_vsr/3` and `c:send_reply/3` for
  messages, `c:persist/4` for stable storage, and the `log_*` callbacks to
  read the log. It runs the timers itself.

  ## Basic Usage

  To create a VSR-enabled service, you need to implement the VsrServer behaviour
  and provide three key components:

  1. **State Machine**: Handles application operations
  2. **Communication Layer**: Routes VSR protocol messages between nodes
  3. **Optional Configuration**: Cluster size, timeouts, etc.

  ### Minimal Example

  ```elixir
  defmodule MyKvStore do
    use VsrServer

    def start_link(opts) do
      node_id = Keyword.fetch!(opts, :node_id)
      cluster_size = Keyword.fetch!(opts, :cluster_size)

      VsrServer.start_link(__MODULE__,
        node_id: node_id,
        cluster_size: cluster_size
      )
    end

    @impl VsrServer
    def init(vsr_state) do
      # Initialize your application state
      my_state = %{vsr: vsr_state, data: %{}}
      {:ok, my_state}
    end

    @impl VsrServer
    def handle_commit(operation, state) do
      # Apply committed operation to your state machine
      case operation do
        {:write, key, value} ->
          new_data = Map.put(state.data, key, value)
          new_state = %{state | data: new_data}
          {new_state, :ok}

        {:read, key} ->
          result = Map.get(state.data, key, {:error, :not_found})
          {state, result}
      end
    end
  end

  # A client sends requests through a `Vsr.Client` proxy:
  {:ok, client} = Vsr.Client.start_link(replicas: [:r1, :r2, :r3])
  :ok = Vsr.Client.request(client, {:write, "key", "value"})
  ```

  ## State Machine Implementation

  The state machine handles application-specific operations. You must implement:

  ### Required Callback: handle_commit/2

  ```elixir
  @callback handle_commit(operation :: term, state :: term) ::
    {new_state :: term, result :: term}
  ```

  This callback is invoked when an operation has been committed by the VSR cluster.
  It should:
  - Apply the operation to your application state
  - Return the updated state and operation result
  - Be deterministic (same operation → same result)

  Example:
  ```elixir
  def handle_commit({:increment, key}, state) do
    current = Map.get(state.counters, key, 0)
    new_counters = Map.put(state.counters, key, current + 1)
    new_state = %{state | counters: new_counters}
    {new_state, {:ok, current + 1}}
  end
  ```

  ## Communication Layer Implementation

  The communication layer is implemented via the `send_vsr/3` callback on your
  module. This callback is invoked whenever VSR needs to send a protocol message
  to another node.

  ### Default Implementation (Erlang Distribution)

  The `use VsrServer` macro provides a default implementation that works with
  Erlang distribution using `send/2`:

  ```elixir
  defmodule MyKvStore do
    use VsrServer  # Provides default send_vsr implementation

    # ... other callbacks
  end
  ```

  The default implementation is:

  ```elixir
  def send_vsr(destination, message, _inner_state) do
    send(destination, {:"$vsr", message})
  end
  ```

  This works when `node_id` values are:
  - PIDs (e.g., `self()`)
  - Registered names (e.g., `:my_server` or `{:global, :my_server}`)
  - Node names (e.g., `:"node1@localhost"` with registered name)

  ### Custom Communication Protocol

  To use a different transport (HTTP, gRPC, JSON-RPC, etc.), override the
  `send_vsr/3` callback:

  ```elixir
  defmodule MyHttpKvStore do
    use VsrServer

    # Override the default send_vsr to use HTTP
    @impl VsrServer
    def send_vsr(dest_node_id, vsr_message, _inner_state) do
      # Serialize VSR message to JSON
      json_body = Jason.encode!(%{
        "type" => message_type(vsr_message),
        "view" => vsr_message.view,
        "data" => serialize_message(vsr_message)
      })

      # Send via HTTP POST to the destination node
      url = "http://\#{dest_node_id}:8080/vsr"
      HTTPoison.post(url, json_body, [{"Content-Type", "application/json"}])
    end

    defp message_type(%Vsr.Message.Prepare{}), do: "prepare"
    defp message_type(%Vsr.Message.PrepareOk{}), do: "prepare_ok"
    defp message_type(%Vsr.Message.Commit{}), do: "commit"
    # ... other message types

    defp serialize_message(%Vsr.Message.Prepare{} = msg) do
      %{
        "op_number" => msg.op_number,
        "operation" => msg.operation,
        "commit_number" => msg.commit_number,
        "leader_id" => msg.leader_id
      }
    end
    # ... other serializers

    # ... other callbacks
  end
  ```

  When receiving messages via your custom transport, deserialize and deliver to VsrServer:

  ```elixir
  defmodule MyHttpHandler do
    def handle_vsr_request(conn) do
      # Deserialize from JSON
      {:ok, json} = Jason.decode(conn.body_params)
      vsr_message = deserialize_vsr_message(json)

      # Deliver to local VsrServer
      VsrServer.vsr_send(conn.assigns.vsr_server, vsr_message)

      # Send HTTP response
      send_resp(conn, 200, "ok")
    end

    defp deserialize_vsr_message(%{"type" => "prepare", "data" => data} = json) do
      %Vsr.Message.Prepare{
        view: json["view"],
        op_number: data["op_number"],
        operation: data["operation"],
        commit_number: data["commit_number"],
        leader_id: data["leader_id"]
      }
    end

    # ... deserialize other message types
  end
  ```

  The key insight is that `send_vsr/3` only handles **outgoing** messages.
  **Incoming** messages are delivered via `VsrServer.vsr_send/2` after your
  custom transport receives and deserializes them.

  ## Clients

  Clients talk to the group through `Vsr.Client`, the client proxy of the
  specification (§5.7). A client sends `Vsr.Message.Request` to the primary;
  backups ignore requests. The primary drops a request older than the
  client's latest, re-sends the REPLY of the latest if it has executed, and
  otherwise processes it.

  When a request executes, the primary calls `send_reply/3` with the client
  id and a `Vsr.Message.Reply`. The default sends `{:"$vsr_reply", reply}` to
  the client id as a process or registered name, which is what `Vsr.Client`
  expects. Override it when clients are reached some other way:

  ```elixir
  @impl VsrServer
  def send_reply(client_id, %Vsr.Message.Reply{} = reply, state) do
    MyTransport.send(client_id, reply)
  end
  ```

  ## Configuration Options

  When starting VsrServer, you can configure:

  ```elixir
  VsrServer.start_link(MyModule,
    # Required
    node_id: :node1,                    # Unique identifier for this node
    cluster_size: 3,                     # Total number of replicas

    # Optional
    replicas: [:node2, :node3],          # Other replica node IDs (auto-computed if not provided)
    heartbeat_interval: 100,             # Primary heartbeat interval (ms)
    primary_inactivity_timeout: 500,     # Backup timeout for primary failure (ms)
    name: {:global, :my_vsr_server}      # GenServer registration
  )
  ```

  Either timer may be set to `:infinity`, in which case the server never
  schedules it. Its timeout then happens only when something else delivers
  the timer message, which lets tests and model checkers decide when a
  primary is suspected to have failed.

  ## Complete Example: Maelstrom Integration

  See `maelstrom-adapter/` directory for a complete example of implementing
  VSR with a custom JSON-based protocol for Jepsen Maelstrom testing.

  Key components:
  - `Maelstrom.Kv` - State machine implementation with custom `send_vsr/3`
  - `Maelstrom.Message` - JSON message serialization
  - `Maelstrom.Stdio` - STDIN/STDOUT message handling

  This demonstrates a complete custom transport implementation without using
  Erlang distribution.

  ## Telemetry Events

  VsrServer emits comprehensive telemetry events for monitoring and debugging.
  See `Vsr.Telemetry` module documentation for complete event reference.

  Example telemetry handler:

  ```elixir
  :telemetry.attach_many(
    "vsr-logger",
    [
      [:vsr, :state, :commit_advance],
      [:vsr, :view_change, :complete],
      [:vsr, :leadership, :start]
    ],
    &handle_vsr_event/4,
    nil
  )

  def handle_vsr_event(event_name, measurements, metadata, _config) do
    Logger.info("VSR Event: \#{inspect(event_name)}")
  end
  ```

  ## Error Handling

  VsrServer follows "let it crash" philosophy:
  - Invalid messages crash the GenServer (supervised recovery)
  - Network failures are handled by retries/timeouts
  - State machine errors crash and require supervisor restart

  For graceful error handling in your state machine:

  ```elixir
  def handle_commit(operation, state) do
    case validate_operation(operation) do
      :ok ->
        # Process operation
        {new_state, result}

      {:error, reason} ->
        # Return error result, state unchanged
        {state, {:error, reason}}
    end
  end
  ```

  ## Testing

  For testing, you can use synchronous operations and inspect state:

  ```elixir
  test "writes are replicated" do
    {:ok, replica1} = start_replica(:r1, 3)
    {:ok, replica2} = start_replica(:r2, 3)
    {:ok, replica3} = start_replica(:r3, 3)

    # Perform operation
    {:ok, client} = Vsr.Client.start_link(replicas: [:r1, :r2, :r3])
    assert :ok == Vsr.Client.request(client, {:write, "key", "value"})

    # Check state is replicated
    state1 = VsrServer.dump(replica1)
    state2 = VsrServer.dump(replica2)

    assert state1.inner.data["key"] == "value"
    assert state2.inner.data["key"] == "value"
  end
  ```
  """

  use GenServer
  require Logger
  require Vsr.Telemetry

  alias Vsr.LogEntry
  alias Vsr.Replica
  alias Vsr.Telemetry

  defmacro __using__(opts) do
    quote location: :keep, bind_quoted: [opts: opts] do
      @behaviour VsrServer

      unless Module.has_attribute?(__MODULE__, :doc) do
        @doc """
        Returns a specification to start this module under a supervisor.

        See `Supervisor`.
        """
      end

      def child_spec(init_arg) do
        default = %{
          id: __MODULE__,
          start: {__MODULE__, :start_link, [init_arg]}
        }

        Supervisor.child_spec(default, unquote(Macro.escape(opts)))
      end

      # Default callback implementations (matching GenServer's pattern)
      @doc false
      def handle_call(msg, _from, state) do
        proc =
          case Process.info(self(), :registered_name) do
            {_, []} -> self()
            {_, name} -> name
          end

        case :erlang.phash2(1, 1) do
          0 ->
            raise "attempted to call GenServer #{inspect(proc)} but no handle_call/3 clause was provided"

          1 ->
            {:stop, {:bad_call, msg}, state}
        end
      end

      @doc false
      def handle_cast(msg, state) do
        proc =
          case Process.info(self(), :registered_name) do
            {_, []} -> self()
            {_, name} -> name
          end

        case :erlang.phash2(1, 1) do
          0 ->
            raise "attempted to cast to GenServer #{inspect(proc)} but no handle_cast/2 clause was provided"

          1 ->
            {:stop, {:bad_cast, msg}, state}
        end
      end

      @doc false
      def handle_info(msg, state) do
        proc =
          case Process.info(self(), :registered_name) do
            {_, []} -> self()
            {_, name} -> name
          end

        :logger.error(
          %{
            label: {VsrServer, :no_handle_info},
            report: %{
              module: __MODULE__,
              message: msg,
              name: proc
            }
          },
          %{
            domain: [:otp, :elixir],
            error_logger: %{tag: :error_msg},
            report_cb: &GenServer.format_report/1
          }
        )

        {:noreply, state}
      end

      @doc false
      def handle_continue(_continue, state) do
        {:noreply, state}
      end

      @doc false
      def terminate(reason, state) do
        :ok
      end

      @doc false
      def code_change(old_vsn, state, extra) do
        {:ok, state}
      end

      # VSR-specific default implementations
      @doc false
      def handle_commit(_operation, vsr_state) do
        {vsr_state, :ok}
      end

      @doc false
      # the default implementation for send_vsr uses `pid`s or atoms as node id's.
      def send_vsr(destination, message, _vsr_state) do
        send(destination, {:"$vsr", message})
      end

      @doc false
      # the default implementation for monitoring nodes uses `pid`s as node id's.
      def monitor_node(pid, message, _vsr_state) do
        Process.monitor(pid)
      end

      @doc false
      # the default implementation for send_reply sends the REPLY to the client id as a
      # process or registered name, as `Vsr.Client` expects. A client that is gone loses it.
      def send_reply(client_id, reply, _vsr_state) when is_pid(client_id) do
        send(client_id, {:"$vsr_reply", reply})
      end

      def send_reply(client_id, reply, _vsr_state) do
        case GenServer.whereis(client_id) do
          nil -> :ok
          pid -> send(pid, {:"$vsr_reply", reply})
        end
      end

      @doc false
      def load_state(_vsr_state), do: nil

      defoverridable child_spec: 1,
                     handle_call: 3,
                     handle_cast: 2,
                     handle_info: 2,
                     handle_continue: 2,
                     terminate: 2,
                     code_change: 3,
                     handle_commit: 2,
                     send_vsr: 3,
                     monitor_node: 3,
                     send_reply: 3,
                     load_state: 1
    end
  end

  # insert docs here.
  @doc """
  Invoked when the server is started. `start_link/3` or `start/3` will
  block until it returns.

  See `c:GenServer.init/1` for general information about the `init/1` callback.

  The `VsrServer` init callback adds an additional `log` term in the success tuple,
  which initializes the VSR log,  This should be a durable, local store for logging
  VSR operations.

  If the log must be initialized at a later stage (for example, via an out-of band
  initialization, then you may return the normal {:ok, state} term)
  """
  @callback init(init_arg :: term) ::
              {:ok, state}
              | {:ok, log, state}
              | {:ok, log, state, timeout | :hibernate | {:continue, continue_arg :: term}}
              | :ignore
              | {:stop, reason :: term}
            when state: term, log: term

  @doc """
  Invoked to handle synchronous `call/3` messages.

  See `c:GenServer.handle_call/3` for general information about this callback.
  Operations reach the state machine through `Vsr.Client`, not this callback.
  """
  @callback handle_call(request :: term, GenServer.from(), state :: term) ::
              {:reply, reply, new_state}
              | {:reply, reply, new_state,
                 timeout | :hibernate | {:continue, continue_arg :: term}}
              | {:noreply, new_state}
              | {:noreply, new_state, timeout | :hibernate | {:continue, continue_arg :: term}}
              | {:stop, reason, reply, new_state}
              | {:stop, reason, new_state}
            when reply: term, new_state: term, reason: term

  @doc """
  Invoked to handle asynchronous `cast/2` messages.

  See `c:GenServer.handle_cast/2` for general information about this callback.

  This callback is optional. If one is not implemented, the server will fail
  if a cast is performed against it.
  """
  @callback handle_cast(request :: term, state :: term) ::
              {:noreply, new_state}
              | {:noreply, new_state, timeout | :hibernate | {:continue, continue_arg :: term}}
              | {:stop, reason :: term, new_state}
            when new_state: term

  @doc """
  Invoked to handle all other messages.

  See `c:GenServer.handle_info/2` for general information about this callback.

  Return values are the same as `c:handle_cast/2`.

  This callback is optional. If one is not implemented, the received message
  will be logged.
  """
  @callback handle_info(msg :: :timeout | term, state :: term) ::
              {:noreply, new_state}
              | {:noreply, new_state, timeout | :hibernate | {:continue, continue_arg :: term}}
              | {:stop, reason :: term, new_state}
            when new_state: term

  @doc """
  Invoked to handle continue instructions.

  See `c:GenServer.handle_info/2` for general information about this callback.

  Return values are the same as `c:handle_cast/2`.

  This callback is optional. If one is not implemented, the server will fail
  if a continue instruction is used.
  """
  @callback handle_continue(continue_arg, state :: term) ::
              {:noreply, new_state}
              | {:noreply, new_state, timeout | :hibernate | {:continue, continue_arg}}
              | {:stop, reason :: term, new_state}
            when new_state: term, continue_arg: term

  @doc """
  Invoked when the server is about to exit. It should do any cleanup required.

  See `c:GenServer.terminate/2` for general information about this callback.

  This callback is optional.
  """
  @callback terminate(reason, state :: term) :: term
            when reason: :normal | :shutdown | {:shutdown, term} | term

  @doc """
  Invoked to change the state of the `VsrServer` when a different version of a
  module is loaded (hot code swapping) and the state's term structure should be
  changed.

  See `c:GenServer.code_change/3` for general information about this callback.

  This callback is optional.
  """
  @callback code_change(old_vsn, state :: term, extra :: term) ::
              {:ok, new_state :: term}
              | {:error, reason :: term}
            when old_vsn: term | {:down, term}

  @doc """
  Invoked when a VSR operation is committed and needs to be applied to the state machine.

  This callback receives the operation that was committed, the current inner state,
  and the full VSR state. It should apply the operation and return the new inner state
  and any result value to be sent back to the client.
  """
  @callback handle_commit(operation :: term, inner_state :: term) ::
              {new_inner_state :: term, result :: term}

  @doc """
  Sends a VSR message to another node in the cluster.

  The default implementation uses PIDs as node identifiers and sends via raw `send/2`.
  Override this for custom communication protocols (e.g., Maelstrom, network protocols).
  """
  @callback send_vsr(node_id :: term, message :: term, inner_state :: term) :: term

  @doc """
  Monitors another node in the cluster for failure detection.

  The default implementation uses `Process.monitor/1` for PID-based node identifiers.
  Override this for custom monitoring mechanisms.
  """
  @callback monitor_node(node_id :: term, message :: term, inner_state :: term) :: reference

  @doc """
  Fetches an entry from the VSR log by operation number.

  Required callback - must be implemented by all VSR modules.
  """
  @callback log_fetch(log :: term, op_number :: non_neg_integer) ::
              {:ok, LogEntry.t()} | {:error, :not_found}

  @doc """
  Gets all entries from the VSR log.

  Required callback - must be implemented by all VSR modules.
  """
  @callback log_get_all(log :: term) :: [LogEntry.t()]

  @doc """
  Gets entries from the specified operation number onwards.

  Required callback - must be implemented by all VSR modules.
  """
  @callback log_get_from(log :: term, op_number :: non_neg_integer) :: [LogEntry.t()]

  @doc """
  Gets the current length (number of entries) in the VSR log.

  Required callback - must be implemented by all VSR modules.
  """
  @callback log_length(log :: term) :: non_neg_integer

  @doc """
  Clears all entries from the VSR log.

  Required callback - must be implemented by all VSR modules.
  """
  @callback log_clear(log :: term) :: new_log :: term

  @doc """
  Sends a message to a client, addressed by its client id: a REPLY
  (SPECIFICATION.md §5.4), or the answer to a restarted client asking for its
  latest request number (§8.1).

  The default sends `{:"$vsr_reply", message}` to the client id as a process
  or registered name, as `Vsr.Client` expects. Override it when clients are
  reached by another transport.
  """
  @callback send_reply(
              client_id :: term,
              message :: Vsr.Message.Reply.t() | Vsr.Message.RequestNumber.t(),
              inner_state :: term
            ) :: term

  @typedoc """
  The replica state that must reach stable storage, with the log, before the
  replica sends any message (SPECIFICATION.md §8).
  """
  @type durable_state :: %{
          view_number: non_neg_integer(),
          status: :normal | :view_change,
          last_normal_view: non_neg_integer(),
          commit_number: non_neg_integer()
        }

  @typedoc """
  The change to the log since the last write: none, entries appended to it,
  or all of it replaced.
  """
  @type log_write :: nil | {:append, [LogEntry.t()]} | {:replace, [LogEntry.t()]}

  @doc """
  Writes the durable state and the change to the log to stable storage, and
  returns the new log.

  The write must be atomic: after a crash the disk holds either all of it or
  none of it. A crash between a log write and a durable-state write would
  restart the replica with a log from one step and a view from another,
  which can make a primary send two different PREPAREs for the same view and
  op-number. VsrServer calls this before it sends any message, client
  replies included, with the state that message reflects, and sends only
  once it returns: the write must be durable when it returns.

  Required callback - must be implemented by all VSR modules.
  """
  @callback persist(
              log :: term,
              durable_state :: durable_state(),
              log_write :: log_write(),
              inner_state :: term
            ) :: new_log :: term

  @doc """
  Reads the durable state last written by `c:persist/4`, when the replica
  starts. Returns `nil` for a replica that has never written any.

  On a restart VsrServer takes `op_number` from the log and re-applies the
  committed operations to the state machine through `c:handle_commit/2`.
  """
  @callback load_state(inner_state :: term) :: durable_state() | nil

  # The server's state: the replica, which `Vsr.Replica` steps, and what the
  # server keeps to carry out the replica's effects. The replica starts once
  # the server has both its cluster and its log (`started`). It is opaque to
  # the modules that use VsrServer.
  @opaque state :: %__MODULE__{
            replica: Replica.t(),
            started: boolean(),
            log: term(),
            persisted: durable_state() | nil,
            heartbeat_interval: timeout(),
            primary_inactivity_timeout: timeout(),
            heartbeat_timer_ref: reference() | nil,
            primary_inactivity_timer_ref: reference() | nil,
            leadership: {reference(), integer()} | nil
          }

  @type node_id :: term
  @type server :: pid | atom

  @enforce_keys [:replica]
  defstruct @enforce_keys ++
              [
                :log,
                :persisted,
                :heartbeat_timer_ref,
                :primary_inactivity_timer_ref,
                :leadership,
                started: false,
                heartbeat_interval: 1000,
                primary_inactivity_timeout: 5000
              ]

  @cluster_fields [:node_id, :replicas, :cluster_size]
  @timer_fields [:heartbeat_interval, :primary_inactivity_timeout]

  # Section 1: Public API

  @doc """
  Starts a VSR server running `module`, linked to the caller.

  `opts` may set the cluster (`:node_id` and `:replicas`, with an optional
  `:cluster_size`), the timers (`:heartbeat_interval`,
  `:primary_inactivity_timeout`), and the replica's starting protocol state
  (`Vsr.Replica.settable_fields/0`). The other options go to
  `c:init/1`, and to `GenServer.start_link/3` (`:name`).
  """
  def start_link(module, opts) do
    verify_required_callbacks!(module)
    GenServer.start_link(__MODULE__, {module, opts}, opts)
  end

  @doc """
  Sets the cluster, when it cannot be known when the server starts. The
  replica starts once the server has both its cluster and its log.

  The cluster is fixed once set: membership changes only through the
  paper's reconfiguration protocol, which VSR does not implement. Setting
  the cluster of a server that has one crashes the server.
  """
  # this API call must be `cast` because it may be sent from within the implementation itself.
  @spec set_cluster(
          server,
          node_id,
          replicas :: Enumerable.t(node_id),
          cluster_size :: non_neg_integer() | nil
        ) :: :ok
  def set_cluster(server, node_id, replicas, cluster_size \\ nil),
    do: GenServer.cast(server, {:"$vsr_set_cluster", node_id, replicas, cluster_size})

  @doc """
  Sets the log, when it cannot be known when the server starts (for example,
  when its setup depends on the cluster). The replica starts once the server
  has both its cluster and its log, restored from the log and the durable
  state `c:load_state/1` reads.

  The log is set once: setting the log of a server that has one crashes the
  server.
  """
  @spec set_log(server, log :: term()) :: :ok
  def set_log(server, log), do: GenServer.cast(server, {:"$vsr_set_log", log})

  @doc """
  Gets the node_id of a VSR server.
  """
  def node_id(server \\ self())

  def node_id(server) when server == self(),
    do: Process.get(:"$vsr_node_id") || raise("not running in a VSR server context")

  def node_id(server), do: GenServer.call(server, :"$vsr_node_id")

  @doc """
  The node ids of every replica in the group, this one included, from inside a
  VSR server's own callbacks.
  """
  def configuration,
    do: Process.get(:"$vsr_configuration") || raise("not running in a VSR server context")

  @doc """
  In certain situations, you may need to send VSR messages *out-of-band* from the normal erlang distribution
  mechanism that VsrServer relies on by default.  In this case you may use this function to send VSR messages
  to VSR servers.
  """
  @spec vsr_send(server, message :: term()) :: term
  def vsr_send(server, message), do: send(server, {:"$vsr", message})

  @doc """
  Dumps the replica state of a VSR server (`Vsr.Replica`), for testing and
  debugging.
  """
  @spec dump(server) :: Replica.t()
  def dump(server), do: GenServer.call(server, :"$vsr_dump")

  # Section 2: GenServer callbacks

  @impl true
  def init({module, opts}) do
    {cluster_opts, opts} = Keyword.split(opts, @cluster_fields)
    {replica_fields, opts} = Keyword.split(opts, Replica.settable_fields())
    {timer_fields, inner_opts} = Keyword.split(opts, @timer_fields)

    replica = Replica.new(module, cluster(cluster_opts), replica_fields)
    state = struct!(%__MODULE__{replica: replica}, timer_fields)
    register_cluster(replica)

    case module.init(inner_opts) do
      {:ok, inner} ->
        # The log is set later (`set_log/2`); the replica does not start until then.
        {:ok, put_inner(state, inner)}

      {:ok, log, inner} ->
        {:ok, state |> put_inner(inner) |> set_log_once(log) |> maybe_start()}

      {:ok, log, inner, extra} ->
        {:ok, state |> put_inner(inner) |> set_log_once(log) |> maybe_start(), extra}

      :ignore ->
        :ignore

      {:stop, reason} ->
        {:stop, reason}
    end
  end

  # ROUTER

  @impl true
  def handle_call(:"$vsr_dump", _from, state), do: dump_impl(state)

  def handle_call(:"$vsr_node_id", _from, state), do: node_id_impl(state)

  def handle_call(message, from, state) do
    message
    |> state.replica.module.handle_call(from, state.replica.inner)
    |> wrap_inner(state)
  end

  @impl true
  def handle_cast({:"$vsr_set_cluster", node_id, replicas, cluster_size}, state),
    do: set_cluster_impl(node_id, replicas, cluster_size, state)

  def handle_cast({:"$vsr_set_log", log}, state), do: set_log_impl(log, state)

  def handle_cast(message, state) do
    message
    |> state.replica.module.handle_cast(state.replica.inner)
    |> wrap_inner(state)
  end

  @impl true
  def handle_info({:"$vsr", _}, %{started: false}),
    do: raise("vsr message received before the replica started")

  def handle_info({:"$vsr", message}, state), do: step_impl(message, state)

  def handle_info(:"$vsr_heartbeat_tick", state), do: step_impl(:heartbeat_tick, state)

  def handle_info(:"$vsr_primary_inactivity_timeout", state),
    do: step_impl(:primary_inactivity_timeout, state)

  def handle_info(message, state) do
    message
    |> state.replica.module.handle_info(state.replica.inner)
    |> wrap_inner(state)
  end

  @impl true
  def handle_continue(continue, state) do
    continue
    |> state.replica.module.handle_continue(state.replica.inner)
    |> wrap_inner(state)
  end

  @impl GenServer
  def terminate(reason, state), do: state.replica.module.terminate(reason, state.replica.inner)

  @impl true
  def code_change(old_vsn, state, extra) do
    case state.replica.module.code_change(old_vsn, state.replica.inner, extra) do
      {:ok, inner} -> {:ok, put_inner(state, inner)}
      {:error, reason} -> {:error, reason}
    end
  end

  # Section 3: Private helpers

  defp dump_impl(state), do: {:reply, state.replica, state}

  defp node_id_impl(state), do: {:reply, state.replica.node_id, state}

  defp set_cluster_impl(
         node_id,
         replicas,
         cluster_size,
         %{replica: %{status: :uninitialized}} = state
       ) do
    replica = Replica.configure(state.replica, node_id, replicas, cluster_size)
    register_cluster(replica)
    {:noreply, maybe_start(%{state | replica: replica})}
  end

  defp set_cluster_impl(_node_id, _replicas, _cluster_size, _state),
    do: raise(ArgumentError, "the cluster of a VSR server is set once")

  defp set_log_impl(log, state), do: {:noreply, state |> set_log_once(log) |> maybe_start()}

  defp set_log_once(%{log: nil} = state, log) when log != nil, do: %{state | log: log}

  defp set_log_once(_state, _log),
    do: raise(ArgumentError, "the log of a VSR server is set once, and is not nil")

  # The replica starts once the server has its cluster and its log.
  defp maybe_start(%{started: false, replica: %{status: status}, log: log} = state)
       when status != :uninitialized and log != nil,
       do: install_log(state, log)

  defp maybe_start(%{started: false} = state), do: state

  # Steps the replica (`Vsr.Replica.step/2`) and carries out its effects.
  defp step_impl(event, state) do
    {replica, effects} = Replica.step(state.replica, event)

    %{state | replica: replica}
    |> apply_effects(effects)
    |> track_leadership()
    |> then(&{:noreply, &1})
  end

  defp cluster(cluster_opts) do
    case {Keyword.fetch(cluster_opts, :node_id), Keyword.fetch(cluster_opts, :replicas)} do
      {{:ok, node_id}, {:ok, replicas}} ->
        {node_id, replicas, Keyword.get(cluster_opts, :cluster_size)}

      {:error, :error} ->
        nil

      {{:ok, _}, :error} ->
        raise ArgumentError, "VSR cluster initialization must define both node_id and replicas"

      {:error, {:ok, _}} ->
        raise ArgumentError, "VSR cluster initialization must define both node_id and replicas"
    end
  end

  # `node_id/1` and `configuration/0` answer from the process dictionary, so
  # that the application's callbacks can ask without calling the server.
  defp register_cluster(%{status: :uninitialized}), do: :ok

  defp register_cluster(replica) do
    others = MapSet.to_list(replica.replicas)
    Process.put(:"$vsr_node_id", replica.node_id)
    Process.put(:"$vsr_configuration", [replica.node_id | others])

    Logger.info(
      "VSR cluster configured: node_id=#{inspect(replica.node_id)}, size=#{replica.cluster_size}, replicas=#{inspect(others)}"
    )
  end

  # Starts the replica from its disk (SPECIFICATION.md §8, correction): the
  # log, and the durable state `c:load_state/1` reads back. Then its timers
  # start. With `Replica.new/3` and the state machine of `c:init/1` before
  # it, this is `Vsr.Laws.ReplicaProperties.reboot/5`, which the proofs
  # restart replicas with.
  defp install_log(state, log) do
    module = state.replica.module
    durable = module.load_state(state.replica.inner)
    replica = Replica.restore(state.replica, module.log_get_all(log), durable)

    timers =
      if Replica.normal_primary?(replica),
        do: [:restart_heartbeat_timer, :stop_primary_inactivity_timer],
        else: [:stop_heartbeat_timer, :restart_primary_inactivity_timer]

    %{state | replica: replica, log: log, persisted: durable, started: true}
    |> apply_effects(timers)
    |> track_leadership()
  end

  defp apply_effects(state, effects), do: Enum.reduce(effects, state, &apply_effect/2)

  # A write that changes nothing on disk is skipped.
  defp apply_effect({:persist, durable, nil}, %{persisted: durable} = state), do: state

  defp apply_effect({:persist, durable, log_write}, state) do
    log = state.replica.module.persist(state.log, durable, log_write, state.replica.inner)
    %{state | log: log, persisted: durable}
  end

  defp apply_effect({:send, node_id, message}, state) do
    state.replica.module.send_vsr(node_id, message, state.replica.inner)
    state
  end

  defp apply_effect({:reply, client_id, message}, state) do
    state.replica.module.send_reply(client_id, message, state.replica.inner)
    state
  end

  defp apply_effect(:restart_heartbeat_timer, state) do
    cancel_timer(state.heartbeat_timer_ref)
    ref = schedule_timer(:"$vsr_heartbeat_tick", state.heartbeat_interval)
    %{state | heartbeat_timer_ref: ref}
  end

  defp apply_effect(:stop_heartbeat_timer, state) do
    cancel_timer(state.heartbeat_timer_ref)
    %{state | heartbeat_timer_ref: nil}
  end

  defp apply_effect(:restart_primary_inactivity_timer, state) do
    cancel_timer(state.primary_inactivity_timer_ref)

    ref =
      schedule_timer(:"$vsr_primary_inactivity_timeout", state.primary_inactivity_timeout)

    %{state | primary_inactivity_timer_ref: ref}
  end

  defp apply_effect(:stop_primary_inactivity_timer, state) do
    cancel_timer(state.primary_inactivity_timer_ref)
    %{state | primary_inactivity_timer_ref: nil}
  end

  # A timer interval of `:infinity` schedules nothing: the timeout then only
  # happens if something else (a test harness, or a model checker's nemesis)
  # delivers the timer message to the server.
  defp schedule_timer(_message, :infinity), do: nil
  defp schedule_timer(message, interval), do: Process.send_after(self(), message, interval)

  defp cancel_timer(nil), do: :ok
  defp cancel_timer(ref), do: Process.cancel_timer(ref)

  # The leadership span runs while the replica is the primary of its view in
  # status normal.
  defp track_leadership(state) do
    case {state.leadership, Replica.normal_primary?(state.replica)} do
      {nil, true} -> start_leadership(state)
      {{_context, _started}, false} -> stop_leadership(state)
      {nil, false} -> state
      {{_context, _started}, true} -> state
    end
  end

  defp start_leadership(state) do
    context = make_ref()
    started = Telemetry.monotonic_time()

    Telemetry.execute(
      [:leadership, :start],
      state.replica,
      %{system_time: System.system_time(), monotonic_time: started},
      %{telemetry_span_context: context}
    )

    %{state | leadership: {context, started}}
  end

  defp stop_leadership(%{leadership: {context, started}} = state) do
    stopped = Telemetry.monotonic_time()

    Telemetry.execute(
      [:leadership, :stop],
      state.replica,
      %{monotonic_time: stopped, duration: stopped - started},
      %{telemetry_span_context: context}
    )

    %{state | leadership: nil}
  end

  defp put_inner(state, inner), do: %{state | replica: Replica.put_inner(state.replica, inner)}

  # The application's callbacks return GenServer results over its own state.
  defp wrap_inner({:reply, reply, inner}, state), do: {:reply, reply, put_inner(state, inner)}

  defp wrap_inner({:reply, reply, inner, extra}, state),
    do: {:reply, reply, put_inner(state, inner), extra}

  defp wrap_inner({:noreply, inner}, state), do: {:noreply, put_inner(state, inner)}

  defp wrap_inner({:noreply, inner, extra}, state),
    do: {:noreply, put_inner(state, inner), extra}

  defp wrap_inner({:stop, reason, reply, inner}, state),
    do: {:stop, reason, reply, put_inner(state, inner)}

  defp wrap_inner({:stop, reason, inner}, state), do: {:stop, reason, put_inner(state, inner)}

  @log_callbacks [
    persist: 4,
    log_fetch: 2,
    log_get_all: 1,
    log_get_from: 2,
    log_length: 1,
    log_clear: 1
  ]

  @vsr_callbacks [
    get_state: 1,
    set_state: 2
  ]

  @required_callbacks @log_callbacks ++ @vsr_callbacks

  defp verify_required_callbacks!(module) do
    for {func, arity} <- @required_callbacks, not function_exported?(module, func, arity) do
      raise ArgumentError, "Module #{module} must implement #{func}/#{arity} callback"
    end
  end
end
