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

    @impl VsrServer
    def send_reply(from, reply, state) do
      # Send reply back to client
      GenServer.reply(from, reply)
    end
  end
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

  ## Client Request Handling

  For client requests, use the `send_reply/3` callback to reply back to clients:

  ```elixir
  @impl VsrServer
  def send_reply(from, reply, state) do
    case from do
      # Standard GenServer from tuple (Erlang distribution)
      {pid, ref} when is_pid(pid) and is_reference(ref) ->
        GenServer.reply(from, reply)

      # Custom from (e.g., HTTP request context)
      %{conn: conn, request_id: req_id} ->
        send_http_response(conn, req_id, reply)

      # JSON-RPC from
      %{"node" => node_id, "from" => client_ref} ->
        send_json_rpc_reply(node_id, client_ref, reply)
    end
  end
  ```

  ## Client Request Deduplication

  VsrServer provides automatic deduplication for client requests using
  `client_id` and `request_id`:

  ```elixir
  # In your client API
  def write(vsr_pid, key, value) do
    client_id = :my_client_1
    request_id = System.unique_integer([:positive])

    VsrServer.client_request(vsr_pid,
      {:write, key, value},
      client_id: client_id,
      request_id: request_id
    )
  end
  ```

  Multiple identical requests (same `client_id` and `request_id`) will:
  - Be processed once
  - All waiting callers receive the same result
  - Prevent duplicate operations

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
    result = VsrServer.client_request(replica1, {:write, "key", "value"})
    assert result == :ok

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

  alias Vsr.Telemetry
  alias Vsr.Message.ClientRequest
  alias Vsr.Message.Prepare
  alias Vsr.Message.PrepareOk
  alias Vsr.Message.Commit
  alias Vsr.Message.StartViewChange
  alias Vsr.Message.DoViewChange
  alias Vsr.Message.StartView
  alias Vsr.Message.GetState
  alias Vsr.Message.NewState
  alias Vsr.Message.Heartbeat
  alias Vsr.LogEntry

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
      # the default implementation for send_reply uses GenServer.reply for standard Erlang distribution.
      def send_reply(from, reply, _vsr_state) do
        GenServer.reply(from, reply)
      end

      @doc false
      # the default implementation keeps nothing: a replica that restarts starts over.
      def persist_state(_durable_state, _vsr_state), do: :ok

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
                     persist_state: 2,
                     load_state: 1
    end
  end

  # insert docs here.
  @typedoc """
  A client request that does not expect a reply.  This should be used sparingly, typically, it is
  better to produce a synchronous reply, even if the response is just an `:ok` acknowledgement.
  """
  @type client_request_noreply :: {:client_request, term()}
  @typedoc """
  A client request that expects a reply.  The `from` parameter is typically a `GenServer.from()` term,
  if the cluster communicates using Erlang distribution.  If it does not, you may encode the `from`
  parameter in a way that is appropriate for the communication protocol used by the cluster.
  """
  @type client_request :: client_request_noreply | {:client_request, from :: term(), term()}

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
  Invoked to handle synchronous `call/3` messages.  Generally, initiating operations
  on the state machine that VSR wraps should be done through this callback.

  See `c:GenServer.handle_call/3` for general information about this callback.

  To initiate a VSR request, use the `:client_request` tuple.
  """
  @callback handle_call(request :: term, GenServer.from(), state :: term) ::
              {:reply, reply, new_state}
              | {:reply, reply, new_state,
                 timeout | :hibernate | {:continue, continue_arg :: term} | client_request_noreply}
              | {:noreply, new_state}
              | {:noreply, new_state,
                 timeout | :hibernate | {:continue, continue_arg :: term} | client_request}
              | {:stop, reason, reply, new_state}
              | {:stop, reason, new_state}
            when reply: term, new_state: term, reason: term

  @doc """
  Invoked to handle asynchronous `cast/2` messages.

  See `c:GenServer.handle_cast/2` for general information about this callback.

  To initiate a VSR request, pass the `:client_request` tuple.  You may use a `from` argument
  in the tuple that has been created by a previous call and stored in the server state.

  This callback is optional. If one is not implemented, the server will fail
  if a cast is performed against it.
  """
  @callback handle_cast(request :: term, state :: term) ::
              {:noreply, new_state}
              | {:noreply, new_state,
                 timeout | :hibernate | {:continue, continue_arg :: term} | client_request}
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
              | {:noreply, new_state,
                 timeout | :hibernate | {:continue, continue_arg :: term} | client_request}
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
              | {:noreply, new_state,
                 timeout | :hibernate | {:continue, continue_arg} | client_request}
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
  Appends an entry to the VSR log.

  Required callback - must be implemented by all VSR modules.
  """
  @callback log_append(log :: term, entry :: LogEntry.t()) :: new_log :: term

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
  Replaces the entire VSR log with new entries.

  Used during state transfer and view changes.
  Required callback - must be implemented by all VSR modules.
  """
  @callback log_replace(log :: term, entries :: [LogEntry.t()]) :: new_log :: term

  @doc """
  Clears all entries from the VSR log.

  Required callback - must be implemented by all VSR modules.
  """
  @callback log_clear(log :: term) :: new_log :: term

  @doc """
  Sends a reply to a client.

  The default implementation uses `GenServer.reply/2` for standard Erlang distribution.
  Override this for custom communication protocols where the `from` parameter
  needs to be handled differently (e.g., encoded node references, message passing).
  """
  @callback send_reply(from :: term, reply :: term, inner_state :: term) :: term

  @typedoc """
  The replica state that must reach stable storage before the replica sends
  any message (SPECIFICATION.md §8). The log is made durable through the
  `log_*` callbacks.
  """
  @type durable_state :: %{
          view_number: non_neg_integer(),
          status: :normal | :view_change,
          last_normal_view: non_neg_integer(),
          commit_number: non_neg_integer()
        }

  @doc """
  Writes the durable state to stable storage.

  VsrServer calls this before it sends any message, client replies included,
  with the state that message reflects, and sends only once it returns: the
  write must be durable when it returns. Implementations may skip a write
  when the state is unchanged.

  The default does nothing, so a replica that restarts starts over. That is
  safe only while no replica ever restarts; see SPECIFICATION.md §8.
  """
  @callback persist_state(durable_state :: durable_state(), inner_state :: term) :: term

  @doc """
  Reads the durable state last written by `c:persist_state/2`, when the
  replica starts. Returns `nil` for a replica that has never written any.

  On a restart VsrServer takes `op_number` from the log and re-applies the
  committed operations to the state machine through `c:handle_commit/2`.
  """
  @callback load_state(inner_state :: term) :: durable_state() | nil

  @enforce_keys [:module]
  defstruct @enforce_keys ++
              [
                :inner,
                :log,
                :cluster_size,
                :replicas,
                :node_id,
                :status,
                view_number: 0,
                op_number: 0,
                commit_number: 0,
                prepare_oks: %{},
                start_view_changes: [],
                do_view_changes: %{},
                do_view_change_sent: false,
                last_normal_view: 0,
                heartbeat_timer_ref: nil,
                primary_inactivity_timer_ref: nil,
                primary_inactivity_timeout: 5000,
                view_change_timeout: 10_000,
                heartbeat_interval: 1000,
                client_table: %{},
                leadership_span_context: nil
              ]

  # the internal implementation of the VSR server state should be opaque to any
  # implementations of vsr_server, they should not depend on access to this information.

  @type node_id :: term
  @typep request_id :: non_neg_integer
  # Waiters can be GenServer.from tuples or custom from terms (e.g., Maelstrom maps)
  @typep client_processing :: {:processing, request_id, waiters :: [term()]}
  @typep client_cached :: {:cached, request_id, result :: term}
  @typep client_entry :: client_processing | client_cached

  defguardp client_entry_request_id(entry) when elem(entry, 1)

  @opaque state :: %__MODULE__{
            module: atom(),
            inner: term(),
            log: term(),
            cluster_size: non_neg_integer(),
            node_id: node_id(),
            replicas: MapSet.t(node_id()),
            status: :uninitialized | :normal | :view_change,
            view_number: non_neg_integer(),
            op_number: non_neg_integer(),
            commit_number: non_neg_integer(),
            prepare_oks: %{optional(node_id()) => non_neg_integer()},
            start_view_changes: [node_id()],
            do_view_changes: %{optional(node_id()) => term()},
            do_view_change_sent: boolean(),
            last_normal_view: non_neg_integer(),
            heartbeat_timer_ref: reference() | nil,
            primary_inactivity_timer_ref: reference() | nil,
            primary_inactivity_timeout: timeout(),
            view_change_timeout: non_neg_integer(),
            heartbeat_interval: timeout(),
            client_table: %{optional(node_id()) => client_entry},
            leadership_span_context: reference() | nil
          }

  def start_link(module, opts) do
    verify_required_callbacks!(module)
    GenServer.start_link(__MODULE__, {module, opts}, opts)
  end

  @impl true
  def init({module, opts}) do
    # Initialize with node_id and replicas?
    %__MODULE__{module: module}
    |> initialize_starting_cluster(opts)
    |> initialize_other_state()
    |> do_inner_init()
  end

  defp initialize_starting_cluster(state, opts) do
    case {Keyword.fetch(opts, :node_id), Keyword.fetch(opts, :replicas)} do
      {{:ok, node_id}, {:ok, replicas}} ->
        cluster_size = Keyword.get(opts, :cluster_size)

        {do_set_cluster(state, node_id, replicas, cluster_size),
         Keyword.drop(opts, [:node_id, :replicas, :cluster_size])}

      {:error, :error} ->
        {%{state | status: :uninitialized}, opts}

      _ ->
        raise "VSR cluster initialization must define both node_id and replicas"
    end
  end

  @durable_fields [:view_number, :status, :last_normal_view, :commit_number, :do_view_change_sent]

  @settable_fields ~w[view_number op_number commit_number last_normal_view heartbeat_timer_ref
  primary_inactivity_timer_ref primary_inactivity_timeout view_change_timeout heartbeat_interval status]a
  defp initialize_other_state({state, opts}) do
    {vsr_state_fields, maybe_inner_opts} = Keyword.split(opts, @settable_fields)
    {struct!(state, vsr_state_fields), maybe_inner_opts}
  end

  # SPECIFICATION.md §8 (correction): a restarted replica carries on from the
  # state it wrote before it last sent anything.
  defp restore_durable_state(state) do
    case state.module.load_state(state.inner) do
      nil ->
        state

      durable ->
        state
        |> struct!(Map.take(durable, @durable_fields))
        |> Map.put(:op_number, get_log_length(state))
        |> replay_committed()
    end
  end

  # The state machine and the client table are in-memory caches of the log:
  # rebuild them by executing the committed prefix again, without replies.
  defp replay_committed(state) do
    %{state | commit_number: 0}
    |> apply_committed_operations(state.commit_number, false)
    |> rebuild_client_table()
  end

  defp do_inner_init({state, opts}) do
    case state.module.init(opts) do
      {:ok, inner_state} ->
        # this is the case where setting the log should be deferred till later.
        # note, we don't start timers until a log exists.
        {:ok, %{state | inner: inner_state}}

      {:ok, log, inner_state} ->
        %{state | inner: inner_state, log: log}
        |> restore_durable_state()
        |> start_timers
        |> then(&{:ok, &1})

      {:ok, log, inner_state, extra} ->
        %{state | inner: inner_state, log: log}
        |> restore_durable_state()
        |> start_timers
        |> then(&{:ok, &1, extra})

      ignore_or_stop ->
        ignore_or_stop
    end
  end

  # API

  @type server :: pid | atom
  @spec set_cluster(
          server,
          node_id,
          replicas :: Enumerable.t(node_id),
          cluster_size :: non_neg_integer() | nil
        ) :: :ok
        when node_id: term
  @spec set_log(server, log :: term()) :: :ok
  @spec vsr_send(server, message :: term()) :: term
  @spec dump(server) :: state()

  # IMPLEMENTATIONS

  @doc """
  In the case that the cluster cannot be known at boot time, this function may be used to set cluster details.
  """
  # this API call must be `cast` because it may be sent from within the implementation itself.
  def set_cluster(server, node_id, replicas, cluster_size \\ nil),
    do: GenServer.cast(server, {:"$vsr_set_cluster", node_id, replicas, cluster_size})

  defp set_cluster_impl(node_id, replicas, cluster_size, state),
    do: {:noreply, do_set_cluster(state, node_id, replicas, cluster_size)}

  @doc """
  In the case that the log cannot be known at boot time (for example, some parameter in the log setup depends
  on the cluster configuration), this function may be used to set the log.
  """
  def set_log(server, log), do: GenServer.cast(server, {:"$vsr_set_log", log})

  def set_log_impl(log, state) do
    %{state | log: log}
    |> restore_durable_state()
    |> start_timers()
    |> then(&{:noreply, &1})
  end

  defp do_set_cluster(state, node_id, replicas, cluster_size) do
    # Create MapSet from replicas, excluding the current node_id
    replicas_set =
      replicas
      |> MapSet.new()
      |> MapSet.delete(node_id)

    # Use provided cluster_size or calculate from current node + replicas
    # +1 for current node
    actual_cluster_size = cluster_size || MapSet.size(replicas_set) + 1

    Process.put(:"$vsr_node_id", node_id)

    Logger.info(
      "VSR cluster configured: node_id=#{node_id}, size=#{actual_cluster_size}, replicas=#{inspect(MapSet.to_list(replicas_set))}"
    )

    %{
      state
      | node_id: node_id,
        cluster_size: actual_cluster_size,
        replicas: replicas_set,
        status: :normal
    }
  end

  @doc """
  Gets the node_id of a VSR server.
  """
  def node_id(server \\ self())

  def node_id(server) when server == self(),
    do: Process.get(:"$vsr_node_id") || raise("not running in a VSR server context")

  def node_id(server), do: GenServer.call(server, :"$vsr_node_id")

  defp node_id_impl(state) do
    {:reply, state.node_id, state}
  end

  @doc """
  In certain situations, you may need to send VSR messages *out-of-band* from the normal erlang distribution
  mechanism that VsrServer relies on by default.  In this case you may use this function to send VSR messages
  to VSR servers.
  """
  def vsr_send(server, message), do: send(server, {:"$vsr", message})

  @doc """
  Dumps the internal state of a VSR server for testing and debugging.
  """
  def dump(server), do: GenServer.call(server, :"$vsr_dump")

  defp dump_impl(state) do
    {:reply, state, state}
  end

  # VSR Protocol Implementation

  # client request handling.
  # - if the node is not primary, wrap the client request in a ClientRequest struct and send
  #   it as a VSR message to the primary node.
  # - if the node is primary, wrap it into a ClientRequest struct and tail-call.
  #
  # REPLIES:
  # replica nodes are responsible for sending replies to the client WHEN the operation is
  # committed, and they must detect that they are the source of the operation.
  # The primary node is responsible for sending replies to the client once the commit
  # message has been transmitted.

  defp client_request_impl(operation, from, state) do
    # this function should be a three-arity function.
    # perform wrapping into the ClientRequest struct (and sending or tail-calling) here.

    # Extract client deduplication info from from parameter if it's a map
    {client_id, request_id} =
      case from do
        %{client_id: cid, request_id: rid} -> {cid, rid}
        _ -> {nil, nil}
      end

    if primary?(state) do
      # If we are primary, wrap into ClientRequest and tail-call the struct version
      client_request = %ClientRequest{
        operation: operation,
        from: from,
        client_id: client_id,
        request_id: request_id
      }

      client_request_impl(client_request, state)
    else
      # If we are not primary, wrap and send to primary node
      primary_node = primary(state)

      client_request = %ClientRequest{
        operation: operation,
        from: from,
        client_id: client_id,
        request_id: request_id
      }

      send_to(state, primary_node, client_request)
      {:noreply, state}
    end
  end

  defp client_request_impl(
         %ClientRequest{
           operation: operation,
           from: from,
           client_id: client_id,
           request_id: request_id
         },
         state
       ) do
    # During network partitions or view changes, a ClientRequest may be forwarded to a node
    # that was primary when the message was sent but is no longer primary when received.
    # Handle this gracefully by checking current primary status and forwarding if needed.
    if not primary?(state) do
      primary_node = primary(state)

      client_request = %ClientRequest{
        operation: operation,
        from: from,
        client_id: client_id,
        request_id: request_id
      }

      send_to(state, primary_node, client_request)
      {:noreply, state}
    else
      cond do
        # §5.2: only a normal primary processes requests; the request is
        # dropped, and the client re-sends it.
        state.status != :normal ->
          {:noreply, state}

        not quorum?(state) ->
          maybe_send_reply({:error, :no_quorum}, from, state)
          {:noreply, state}

        # Client deduplication: check if we've seen this request before
        client_id && request_id ->
          case Map.fetch(state.client_table, client_id) do
            :error ->
              # First request from this client - process normally
              process_new_client_request(state, operation, from, client_id, request_id)

            {:ok, client_entry} when request_id > client_entry_request_id(client_entry) ->
              # Newer request from same client - process and update cache
              process_new_client_request(state, operation, from, client_id, request_id)

            {:ok, {:cached, ^request_id, cached_result}} ->
              maybe_send_reply(cached_result, from, state)
              {:noreply, state}

            {:ok, {:cached, cached_request_id, _cached_result}}
            when request_id < cached_request_id ->
              # Older request - drop without reply (client should have already received response)
              {:noreply, state}

            {:ok, {:processing, ^request_id, waiters}} ->
              # Duplicate request while processing - add to waiter list
              updated_entry = {:processing, request_id, [from | waiters]}
              updated_table = Map.put(state.client_table, client_id, updated_entry)
              {:noreply, %{state | client_table: updated_table}}

            _ ->
              # Different request_id while processing (shouldn't happen with proper client behavior)
              # Drop the request
              {:noreply, state}
          end

        :else ->
          # No client deduplication info - process normally (backwards compatibility)
          process_new_client_request(state, operation, from, client_id, request_id)
      end
    end
  end

  defp maybe_send_reply(what, from, state) do
    if from, do: state.module.send_reply(from, what, state.inner)
  end

  # §5.2 step 2: the primary appends the request and sends PREPARE.
  defp process_new_client_request(state, operation, from, client_id, request_id) do
    Telemetry.execute(
      [:protocol, :client_request, :start],
      state,
      %{count: 1},
      %{
        operation: inspect(operation),
        client_id: client_id,
        request_id: request_id
      }
    )

    new_state =
      append_log_entry(state, %LogEntry{
        view: state.view_number,
        op_number: state.op_number + 1,
        operation: operation,
        sender_id: from
      })

    prepare_msg = %Prepare{
      view: new_state.view_number,
      op_number: new_state.op_number,
      operation: operation,
      commit_number: new_state.commit_number,
      from: from,
      leader_id: new_state.node_id
    }

    Telemetry.execute(
      [:protocol, :prepare, :sent],
      new_state,
      %{count: MapSet.size(new_state.replicas)},
      %{}
    )

    broadcast(new_state, prepare_msg)

    # With f = 0 (a group of one) the operation is committed at once (§5.4).
    {:noreply, commit_prepared(new_state)}
  end

  # §5.1: PREPARE, PREPARE-OK and COMMIT are processed only in status normal
  # and for the receiver's own view. A message of a later view means the
  # receiver is behind (§7, case 2).
  defp normal_message_view(view, state) do
    cond do
      state.status != :normal -> :drop
      view < state.view_number -> :drop
      view > state.view_number -> :later
      true -> :current
    end
  end

  # §5.3
  defp prepare_impl(%Prepare{} = prepare, state) do
    Telemetry.execute(
      [:protocol, :prepare, :received],
      state,
      %{count: 1},
      %{
        prepare_view: prepare.view,
        prepare_op_number: prepare.op_number,
        sender: prepare.leader_id
      }
    )

    case normal_message_view(prepare.view, state) do
      :drop ->
        {:noreply, state}

      :later ->
        {:noreply,
         start_state_transfer(state, prepare.view, primary_for_view(prepare.view, state))}

      :current ->
        {:noreply, state |> reset_primary_inactivity_timer() |> accept_prepare(prepare)}
    end
  end

  defp accept_prepare(state, prepare) do
    cond do
      # Only backups accept PREPAREs.
      primary?(state) ->
        state

      # A duplicate: the backup has this entry from this view already (step 2).
      prepare.op_number <= state.op_number ->
        state

      # A gap: the backup never adds an entry out of order, and asks for the
      # requests it is missing (step 1, §7 case 1).
      prepare.op_number > state.op_number + 1 ->
        request_missing_operations(state)

      # Step 3, then step 4: the commit-number applies as in COMMIT (§5.5).
      true ->
        new_state =
          state
          |> append_log_entry(%LogEntry{
            view: prepare.view,
            op_number: prepare.op_number,
            operation: prepare.operation,
            sender_id: prepare.from
          })
          |> apply_commit_number(prepare.commit_number)

        send_prepare_ok(new_state)
        new_state
    end
  end

  # §5.4
  defp prepare_ok_impl(%PrepareOk{} = prepare_ok, state) do
    Telemetry.execute(
      [:protocol, :prepare_ok, :received],
      state,
      %{count: 1},
      %{
        prepare_ok_op_number: prepare_ok.op_number,
        from: prepare_ok.replica
      }
    )

    case normal_message_view(prepare_ok.view, state) do
      :drop ->
        {:noreply, state}

      # The sender is in the later view, so it can answer GET-STATE.
      :later ->
        {:noreply, start_state_transfer(state, prepare_ok.view, prepare_ok.replica)}

      :current ->
        if primary?(state) and prepare_ok.replica != state.node_id do
          # A PREPARE-OK for op n says the sender has prepared every op up to
          # n, so only the largest op-number of each backup is kept.
          acked = max(Map.get(state.prepare_oks, prepare_ok.replica, 0), prepare_ok.op_number)
          prepare_oks = Map.put(state.prepare_oks, prepare_ok.replica, acked)
          {:noreply, commit_prepared(%{state | prepare_oks: prepare_oks})}
        else
          {:noreply, state}
        end
    end
  end

  # §5.4: op n is committed once f different backups have prepared it, besides
  # the primary. The primary then executes up to it, and sends COMMIT (§5.6).
  defp commit_prepared(state) do
    f = div(state.cluster_size - 1, 2)

    # The largest op-number that f different backups have all prepared.
    prepared_by_f =
      if f == 0 do
        state.op_number
      else
        case state.prepare_oks |> Map.values() |> Enum.sort(:desc) |> Enum.drop(f - 1) do
          [op_number | _] -> min(op_number, state.op_number)
          [] -> 0
        end
      end

    if prepared_by_f > state.commit_number do
      Telemetry.execute(
        [:replication, :quorum_reached],
        state,
        %{count: 1, ack_count: f + 1, required: f + 1},
        %{
          extra_op_number: prepared_by_f
        }
      )

      new_state = apply_committed_operations(state, prepared_by_f)

      Telemetry.execute(
        [:protocol, :commit, :sent],
        new_state,
        %{count: MapSet.size(new_state.replicas)},
        %{
          extra_commit_number: prepared_by_f
        }
      )

      broadcast(new_state, %Commit{view: new_state.view_number, commit_number: prepared_by_f})
      new_state
    else
      state
    end
  end

  # §5.5
  defp commit_impl(%Commit{} = commit, state) do
    Telemetry.execute(
      [:protocol, :commit, :received],
      state,
      %{count: 1},
      %{received_commit_number: commit.commit_number}
    )

    case normal_message_view(commit.view, state) do
      :drop ->
        {:noreply, state}

      :later ->
        {:noreply, start_state_transfer(state, commit.view, primary_for_view(commit.view, state))}

      :current ->
        state = reset_primary_inactivity_timer(state)

        if primary?(state),
          do: {:noreply, state},
          else: {:noreply, apply_commit_number(state, commit.commit_number)}
    end
  end

  # §5.5: execute the operations up to k. A backup never advances its
  # commit-number past an entry it does not have: it asks for the missing
  # requests instead (§7, case 1).
  defp apply_commit_number(state, commit_number) do
    cond do
      commit_number <= state.commit_number -> state
      commit_number > state.op_number -> request_missing_operations(state)
      true -> apply_committed_operations(state, commit_number)
    end
  end

  # §7 case 1: the requests after op_number, from the primary.
  defp request_missing_operations(state) do
    send_get_state(state, state.op_number, primary(state))
    state
  end

  # §5.1, §7 case 2 (correction): a replica that hears of a later view moves
  # to it in status view-change, keeping its log until the NEW-STATE arrives,
  # and asks for the requests after its commit_number.
  defp start_state_transfer(state, view, target) do
    Telemetry.execute(
      [:state, :status_change],
      state,
      %{count: 1},
      %{
        old_status: state.status,
        new_status: :view_change
      }
    )

    new_state = enter_view(state, view)
    send_get_state(new_state, new_state.commit_number, target)
    new_state
  end

  # GET-STATE goes to one of the other replicas (§7).
  defp send_get_state(%{node_id: node_id}, _op_number, node_id), do: :ok

  defp send_get_state(state, op_number, target) do
    Telemetry.execute([:state_transfer, :request_sent], state, %{count: 1}, %{to: target})

    send_to(state, target, %GetState{
      view: state.view_number,
      op_number: op_number,
      sender: state.node_id
    })
  end

  # §7: only a normal replica in the requester's view answers, with its log
  # after the requester's op-number.
  defp get_state_impl(%GetState{} = get_state, state) do
    Telemetry.execute(
      [:state_transfer, :request_received],
      state,
      %{count: 1},
      %{from: get_state.sender}
    )

    if state.status == :normal and get_state.view == state.view_number and
         get_state.sender != state.node_id and get_state.op_number <= state.op_number do
      entries = log_get_from(state, get_state.op_number + 1)

      Telemetry.execute(
        [:state_transfer, :snapshot_sent],
        state,
        %{count: 1, entries_count: length(entries)},
        %{to: get_state.sender}
      )

      send_to(state, get_state.sender, %NewState{
        view: state.view_number,
        log: entries,
        op_number: state.op_number,
        commit_number: state.commit_number,
        leader_id: state.node_id
      })
    end

    {:noreply, state}
  end

  # §7: install a NEW-STATE for the current view. In case 1 the replica is
  # normal and asked for the requests after its op-number; in case 2 it is
  # waiting in view-change after a later view and asked for those after its
  # commit-number.
  defp new_state_impl(%NewState{} = new_state, state) do
    Telemetry.execute(
      [:state_transfer, :snapshot_received],
      state,
      %{count: 1, entries_count: length(new_state.log)},
      %{from: new_state.leader_id}
    )

    after_op = new_state.op_number - length(new_state.log)

    cond do
      new_state.view != state.view_number or after_op < 0 ->
        {:noreply, state}

      state.status == :normal and after_op == state.op_number ->
        {:noreply, install_new_state(state, new_state, get_all_log_entries(state))}

      state.status == :view_change and after_op == state.commit_number ->
        prefix = Enum.take(get_all_log_entries(state), state.commit_number)
        {:noreply, install_new_state(state, new_state, prefix)}

      true ->
        {:noreply, state}
    end
  end

  # §7: the log becomes `prefix ++ l`, the replica is normal in its view, and
  # it executes up to k. (correction) It then acknowledges its new op-number.
  defp install_new_state(state, new_state, prefix) do
    new_state =
      %{
        state
        | op_number: new_state.op_number,
          status: :normal,
          last_normal_view: state.view_number
      }
      |> replace_log(prefix ++ new_state.log)
      |> rebuild_client_table()
      |> apply_commit_number(new_state.commit_number)
      |> reset_primary_inactivity_timer()

    send_prepare_ok(new_state)
    new_state
  end

  defp heartbeat_impl(heartbeat, state) do
    Telemetry.execute(
      [:timer, :heartbeat_received],
      state,
      %{count: 1},
      %{
        heartbeat_view: heartbeat.view,
        from: heartbeat.leader_id
      }
    )

    if heartbeat.view == state.view_number and heartbeat.leader_id == primary(state) do
      {:noreply, reset_primary_inactivity_timer(state)}
    else
      {:noreply, state}
    end
  end

  # §6.1, §6.2: a START-VIEW-CHANGE for a later view starts a view change; one
  # for the current view, while in view-change, is counted.
  defp start_view_change_impl(%StartViewChange{} = start_view_change, state) do
    cond do
      start_view_change.view > state.view_number ->
        new_state =
          state
          |> start_view_change(start_view_change.view)
          |> count_start_view_change(start_view_change.replica)

        {:noreply, new_state}

      start_view_change.view == state.view_number and state.status == :view_change ->
        {:noreply, count_start_view_change(state, start_view_change.replica)}

      :else ->
        {:noreply, state}
    end
  end

  # §6.1: move to view `view` in status view-change and send START-VIEW-CHANGE
  # to the other replicas.
  defp start_view_change(state, view) do
    Telemetry.execute(
      [:view_change, :start],
      state,
      %{count: 1},
      %{
        old_view: state.view_number,
        new_view: view,
        old_status: state.status
      }
    )

    Telemetry.execute(
      [:state, :status_change],
      state,
      %{count: 1},
      %{
        old_status: state.status,
        new_status: :view_change
      }
    )

    new_state = enter_view(state, view)
    broadcast(new_state, %StartViewChange{view: view, replica: new_state.node_id})
    maybe_send_do_view_change(new_state)
  end

  # Moves to a later view in status view-change (§6.1, §7 case 2), with the
  # bookkeeping of the new view empty. `last_normal_view` is the view just
  # left only if the replica was normal in it.
  defp enter_view(state, view) do
    if primary?(state) and state.leadership_span_context do
      Telemetry.execute(
        [:leadership, :stop],
        state,
        %{monotonic_time: System.monotonic_time(), duration: 0},
        %{telemetry_span_context: state.leadership_span_context}
      )
    end

    last_normal_view =
      if state.status == :normal, do: state.view_number, else: state.last_normal_view

    reset_primary_inactivity_timer(%{
      state
      | view_number: view,
        status: :view_change,
        last_normal_view: last_normal_view,
        prepare_oks: %{},
        start_view_changes: [],
        do_view_changes: %{},
        do_view_change_sent: false,
        leadership_span_context: nil
    })
  end

  # §6.2: START-VIEW-CHANGEs for the current view, from replicas other than
  # this one, each counted once.
  defp count_start_view_change(state, replica) do
    start_view_changes =
      if replica == state.node_id or replica in state.start_view_changes,
        do: state.start_view_changes,
        else: [replica | state.start_view_changes]

    Telemetry.execute(
      [:view_change, :vote_received],
      state,
      %{vote_count: length(start_view_changes), required: div(state.cluster_size - 1, 2)},
      %{
        from: replica
      }
    )

    maybe_send_do_view_change(%{state | start_view_changes: start_view_changes})
  end

  # §6.2: once START-VIEW-CHANGEs for the current view have come from f other
  # replicas, send DO-VIEW-CHANGE to the primary of the view, once per view.
  defp maybe_send_do_view_change(state) do
    if length(state.start_view_changes) >= div(state.cluster_size - 1, 2) and
         not state.do_view_change_sent do
      new_primary = primary_for_view(state.view_number, state)

      do_view_change_msg = %DoViewChange{
        view: state.view_number,
        log: get_all_log_entries(state),
        last_normal_view: state.last_normal_view,
        op_number: state.op_number,
        commit_number: state.commit_number,
        from: state.node_id
      }

      Telemetry.execute(
        [:view_change, :do_view_change, :sent],
        state,
        %{count: 1},
        %{
          to: new_primary
        }
      )

      # Durable before it is sent (§8): a restarted replica must not send a
      # second DO-VIEW-CHANGE for the view.
      new_state = %{state | do_view_change_sent: true}
      send_to(new_state, new_primary, do_view_change_msg)
      new_state
    else
      state
    end
  end

  # §6.3, and §6.1 for a DO-VIEW-CHANGE of a later view.
  defp do_view_change_impl(%DoViewChange{} = do_view_change, state) do
    Telemetry.execute(
      [:view_change, :do_view_change, :received],
      state,
      %{count: 1},
      %{
        from: do_view_change.from
      }
    )

    state =
      if do_view_change.view > state.view_number,
        do: start_view_change(state, do_view_change.view),
        else: state

    if do_view_change.view == state.view_number and state.status == :view_change and
         primary?(state) do
      # At most one DO-VIEW-CHANGE per sender.
      do_view_changes = Map.put_new(state.do_view_changes, do_view_change.from, do_view_change)
      {:noreply, maybe_start_view(%{state | do_view_changes: do_view_changes})}
    else
      {:noreply, state}
    end
  end

  # §6.3: with DO-VIEW-CHANGEs from f + 1 different replicas, its own among
  # them, the new primary takes the log with the largest last_normal_view,
  # then the largest op-number, executes up to the largest commit-number, and
  # sends START-VIEW.
  defp maybe_start_view(state) do
    messages = Map.values(state.do_view_changes)

    if length(messages) > div(state.cluster_size - 1, 2) and
         Map.has_key?(state.do_view_changes, state.node_id) do
      best = Enum.max_by(messages, &{&1.last_normal_view, length(&1.log)})
      commit_number = messages |> Enum.map(& &1.commit_number) |> Enum.max()

      new_state =
        %{
          state
          | op_number: length(best.log),
            status: :normal,
            last_normal_view: state.view_number,
            do_view_changes: %{},
            start_view_changes: []
        }
        |> replace_log(best.log)
        |> rebuild_client_table()
        |> apply_committed_operations(commit_number)

      Telemetry.execute(
        [:state, :status_change],
        state,
        %{count: 1},
        %{
          old_status: state.status,
          new_status: :normal
        }
      )

      broadcast(new_state, %StartView{
        view: new_state.view_number,
        log: get_all_log_entries(new_state),
        op_number: new_state.op_number,
        commit_number: new_state.commit_number
      })

      new_state
      |> reset_primary_inactivity_timer()
      |> start_heartbeat_timer()
    else
      state
    end
  end

  # §6.4: accepted only from another replica, for a later view, or for the
  # current one while still in view-change.
  defp start_view_impl(%StartView{} = start_view, state) do
    if primary_for_view(start_view.view, state) != state.node_id and
         (start_view.view > state.view_number or
            (start_view.view == state.view_number and state.status == :view_change)) do
      Telemetry.execute(
        [:view_change, :complete],
        state,
        %{count: 1},
        %{
          old_view: state.view_number,
          new_view: start_view.view,
          old_status: state.status
        }
      )

      Telemetry.execute(
        [:state, :view_change],
        state,
        %{count: 1},
        %{
          old_view: state.view_number,
          new_view: start_view.view
        }
      )

      Telemetry.execute(
        [:state, :status_change],
        state,
        %{count: 1},
        %{
          old_status: state.status,
          new_status: :normal
        }
      )

      # commit_number is left for apply_committed_operations to advance: it
      # never moves backwards (M2).
      final_state =
        %{
          state
          | view_number: start_view.view,
            status: :normal,
            last_normal_view: start_view.view,
            op_number: length(start_view.log),
            prepare_oks: %{},
            start_view_changes: [],
            do_view_changes: %{},
            leadership_span_context: nil
        }
        |> replace_log(start_view.log)
        |> rebuild_client_table()
        |> apply_committed_operations(start_view.commit_number)
        |> reset_primary_inactivity_timer()

      # Acknowledge the uncommitted suffix: one PREPARE-OK for the op-number
      # covers every earlier operation (§5.4).
      if final_state.commit_number < final_state.op_number, do: send_prepare_ok(final_state)

      {:noreply, final_state}
    else
      {:noreply, state}
    end
  end

  # §6.1: the primary-inactivity timer expired.
  defp start_timeout_view_change(state) do
    Telemetry.execute(
      [:timer, :primary_timeout],
      state,
      %{count: 1},
      %{}
    )

    {:noreply, start_view_change(state, state.view_number + 1)}
  end

  defp primary_for_view(view_number, state) do
    all_replicas = [state.node_id | MapSet.to_list(state.replicas)]
    # The configuration is sorted in Erlang term order, which every node computes
    # identically (SPECIFICATION.md §2).
    sorted_replicas = Enum.sort(all_replicas)
    replica_count = length(sorted_replicas)

    if replica_count > 0 do
      # configuration[v mod n]
      sorted_replicas |> Enum.drop(rem(view_number, replica_count)) |> hd()
    else
      state.node_id
    end
  end

  # Helper functions

  defp primary?(state) do
    state.node_id == primary(state)
  end

  defp primary(%{status: :uninitialized}) do
    nil
  end

  defp primary(state) do
    primary_for_view(state.view_number, state)
  end

  # A normal primary sends heartbeats and does not time out on itself; every
  # other replica runs the primary-inactivity timer (§5.6, §6.1, §6.6).
  defp normal_primary?(state), do: state.status == :normal and primary?(state)

  defp quorum?(state) do
    # Count currently connected replicas (including self)
    # +1 for self
    connected_count = MapSet.size(state.replicas) + 1
    # Check if connected nodes form a majority of the total cluster
    connected_count > div(state.cluster_size, 2)
  end

  # Executes the operations up to `new_commit_number` (§5.4, §5.5), recording
  # each result in the client table. Only the primary replies to clients.
  defp apply_committed_operations(state, new_commit_number, reply? \\ true) do
    if new_commit_number > state.commit_number do
      old_commit_number = state.commit_number
      log_entries = get_log_entries_range(state, state.commit_number + 1, new_commit_number)

      {new_inner, operation_results} =
        Enum.reduce(log_entries, {state.inner, []}, fn entry, {inner_acc, results_acc} ->
          # Execute operation with telemetry span
          {new_inner, result} =
            Telemetry.span(
              [:state_machine, :operation],
              state,
              %{extra_op_number: entry.op_number, operation: inspect(entry.operation)},
              fn -> state.module.handle_commit(entry.operation, inner_acc) end
            )

          {new_inner, [{result, entry.sender_id} | results_acc]}
        end)

      Telemetry.execute(
        [:state, :commit_advance],
        state,
        %{operations_committed: new_commit_number - old_commit_number},
        %{
          old_commit_number: old_commit_number,
          new_commit_number: new_commit_number
        }
      )

      replying? = reply? and primary?(state)

      # A REPLY is a message too: the new commit-number is durable first (§8).
      if replying?, do: persist_durable_state(%{state | commit_number: new_commit_number})

      client_table =
        operation_results
        |> Enum.reverse()
        |> Enum.reduce(state.client_table, fn {result, sender_id}, table ->
          record_result(table, sender_id, result, replying?, state)
        end)

      %{
        state
        | commit_number: new_commit_number,
          inner: new_inner,
          client_table: client_table
      }
    else
      state
    end
  end

  # §5.4 step 3, §5.5 step 3: the result of an executed request goes into the
  # client table, and the primary sends it to the client, and to any
  # duplicate requests waiting for it.
  defp record_result(
         table,
         %{client_id: client_id, request_id: request_id} = sender_id,
         result,
         reply?,
         state
       )
       when not is_nil(client_id) and not is_nil(request_id) do
    if reply? do
      case Map.get(table, client_id) do
        {:processing, ^request_id, waiters} ->
          Enum.each(waiters, &state.module.send_reply(&1, result, state.inner))

        _ ->
          :ok
      end

      state.module.send_reply(sender_id, result, state.inner)
    end

    case Map.get(table, client_id) do
      {_, recorded, _} when recorded > request_id -> table
      _ -> Map.put(table, client_id, {:cached, request_id, result})
    end
  end

  defp record_result(table, sender_id, result, reply?, state) do
    if reply? and sender_id, do: state.module.send_reply(sender_id, result, state.inner)
    table
  end

  # §5.2, §5.3: a request appended to the log is the latest of its client.
  defp record_request(table, %{client_id: client_id, request_id: request_id})
       when not is_nil(client_id) and not is_nil(request_id) do
    case Map.get(table, client_id) do
      {_, recorded, _} when recorded >= request_id -> table
      _ -> Map.put(table, client_id, {:processing, request_id, []})
    end
  end

  defp record_request(table, _sender_id), do: table

  # §6.5: after a new log is installed, the client table keeps the results of
  # executed requests, which every later log holds too, and records each
  # request after the commit-number as not yet executed.
  defp rebuild_client_table(state) do
    executed =
      state.client_table
      |> Enum.filter(fn {_client_id, entry} -> elem(entry, 0) == :cached end)
      |> Map.new()

    client_table =
      state
      |> get_all_log_entries()
      |> Enum.drop(state.commit_number)
      |> Enum.reduce(executed, &record_request(&2, &1.sender_id))

    %{state | client_table: client_table}
  end

  # §5.3 step 3, §6.4: PREPARE-OK for the replica's op-number, to the primary.
  # A primary has nothing to acknowledge to itself.
  defp send_prepare_ok(state) do
    if not primary?(state), do: send_prepare_ok_to(state, primary(state))
  end

  defp send_prepare_ok_to(state, primary_node) do
    Telemetry.execute(
      [:protocol, :prepare_ok, :sent],
      state,
      %{count: 1},
      %{
        extra_op_number: state.op_number,
        to: primary_node
      }
    )

    send_to(state, primary_node, %PrepareOk{
      view: state.view_number,
      op_number: state.op_number,
      replica: state.node_id
    })
  end

  defp broadcast(%{status: :uninitialized}, _message) do
    # No-op when uninitialized
  end

  defp broadcast(state, message) do
    persist_durable_state(state)

    Enum.each(MapSet.to_list(state.replicas), fn replica ->
      send_vsr(state, replica, message)
    end)
  end

  defp send_to(state, node_id, message) do
    persist_durable_state(state)
    send_vsr(state, node_id, message)
  end

  defp send_vsr(state, node_id, message) do
    state.module.send_vsr(node_id, message, state.inner)
  end

  # SPECIFICATION.md §8 (correction): the state is durable before any message leaves.
  defp persist_durable_state(state) do
    state.module.persist_state(Map.take(state, @durable_fields), state.inner)
  end

  # Log operations

  # Appends the next entry: op_number := n, and the request is the latest of
  # its client (§5.2, §5.3).
  defp append_log_entry(state, entry) do
    new_log = log_append(state, entry)

    Telemetry.execute(
      [:replication, :log_append],
      state,
      %{count: 1, log_length: entry.op_number},
      %{
        extra_op_number: entry.op_number
      }
    )

    %{
      state
      | log: new_log,
        op_number: entry.op_number,
        client_table: record_request(state.client_table, entry.sender_id)
    }
  end

  defp get_log_length(state) do
    log_length(state)
  end

  defp get_all_log_entries(state) do
    log_get_all(state)
  end

  defp get_log_entries_range(state, start_op, end_op) do
    get_all_log_entries(state)
    |> Enum.filter(fn entry ->
      entry.op_number >= start_op and entry.op_number <= end_op
    end)
    |> Enum.sort_by(& &1.op_number)
  end

  defp replace_log(state, entries) do
    new_log = log_replace(state, entries)
    %{state | log: new_log}
  end

  # Timer management
  defp start_timers(state) do
    {heartbeat_ref, span_context} =
      if normal_primary?(state) do
        # Emit leadership span start event
        span_ctx = make_ref()

        Telemetry.execute(
          [:leadership, :start],
          state,
          %{
            system_time: System.system_time(),
            monotonic_time: System.monotonic_time()
          },
          %{
            telemetry_span_context: span_ctx
          }
        )

        timer_ref = schedule_timer(:"$vsr_heartbeat_tick", state.heartbeat_interval)
        {timer_ref, span_ctx}
      else
        {nil, nil}
      end

    inactivity_ref =
      if not normal_primary?(state) do
        schedule_timer(:"$vsr_primary_inactivity_timeout", state.primary_inactivity_timeout)
      else
        nil
      end

    %{
      state
      | heartbeat_timer_ref: heartbeat_ref,
        primary_inactivity_timer_ref: inactivity_ref,
        leadership_span_context: span_context
    }
  end

  defp reset_primary_inactivity_timer(state) do
    if state.primary_inactivity_timer_ref do
      Process.cancel_timer(state.primary_inactivity_timer_ref)
    end

    new_ref =
      if not normal_primary?(state) do
        schedule_timer(:"$vsr_primary_inactivity_timeout", state.primary_inactivity_timeout)
      else
        nil
      end

    %{state | primary_inactivity_timer_ref: new_ref}
  end

  defp start_heartbeat_timer(state) do
    if state.heartbeat_timer_ref do
      Process.cancel_timer(state.heartbeat_timer_ref)
    end

    {new_ref, span_context} =
      if normal_primary?(state) do
        # Emit leadership span start event
        span_ctx = make_ref()

        Telemetry.execute(
          [:leadership, :start],
          state,
          %{
            system_time: System.system_time(),
            monotonic_time: System.monotonic_time()
          },
          %{
            telemetry_span_context: span_ctx
          }
        )

        timer_ref = schedule_timer(:"$vsr_heartbeat_tick", state.heartbeat_interval)
        {timer_ref, span_ctx}
      else
        {nil, nil}
      end

    %{state | heartbeat_timer_ref: new_ref, leadership_span_context: span_context}
  end

  # A timer interval of `:infinity` schedules nothing: the timeout then only
  # happens if something else (a test harness, or a model checker's nemesis)
  # delivers the timer message to the server.
  defp schedule_timer(_message, :infinity), do: nil
  defp schedule_timer(message, interval), do: Process.send_after(self(), message, interval)

  # Log callback adapters
  defp log_append(state, entry), do: state.module.log_append(state.log, entry)
  defp log_length(state), do: state.module.log_length(state.log)
  defp log_get_all(state), do: state.module.log_get_all(state.log)
  defp log_get_from(state, op_number), do: state.module.log_get_from(state.log, op_number)
  defp log_replace(state, entries), do: state.module.log_replace(state.log, entries)

  # ROUTER

  # Privileged VSR handlers
  @impl true
  def handle_call(:"$vsr_dump", _from, state) do
    dump_impl(state)
  end

  def handle_call(:"$vsr_node_id", _from, state) do
    node_id_impl(state)
  end

  def handle_call(message, from, state) do
    message
    |> state.module.handle_call(from, state.inner)
    |> wrap_reply(state)
    |> wrap_noreply(state)
    |> persist_changes(state)
  end

  @impl true
  def handle_cast({:"$vsr_set_cluster", node_id, replicas, cluster_size}, state),
    do: set_cluster_impl(node_id, replicas, cluster_size, state)

  def handle_cast({:"$vsr_set_log", log}, state), do: set_log_impl(log, state)

  def handle_cast(other, state) do
    other
    |> state.module.handle_cast(state.inner)
    |> wrap_noreply(state)
  end

  @impl true
  def handle_info({:"$vsr", _}, %{status: :uninitialized}),
    do: raise("vsr message received while uninitialized")

  def handle_info({:"$vsr", vsr_message}, state) do
    vsr_message
    |> route_vsr_message(state)
    |> persist_changes(state)
  end

  def handle_info(:"$vsr_heartbeat_tick", state) do
    if normal_primary?(state) do
      heartbeat_msg = %Heartbeat{
        view: state.view_number,
        leader_id: state.node_id
      }

      # Emit telemetry for heartbeat sent
      Telemetry.execute(
        [:timer, :heartbeat_sent],
        state,
        %{count: MapSet.size(state.replicas)},
        %{}
      )

      broadcast(state, heartbeat_msg)
      new_state = start_heartbeat_timer(state)
      {:noreply, new_state}
    else
      {:noreply, state}
    end
  end

  # §6.1, §6.6: a replica times out unless it is the normal primary; a view
  # change that stalls times out too, and moves on to the next view.
  def handle_info(:"$vsr_primary_inactivity_timeout", state) do
    if normal_primary?(state),
      do: {:noreply, state},
      else: state |> start_timeout_view_change() |> persist_changes(state)
  end

  def handle_info(other, state) do
    other
    |> state.module.handle_info(state.inner)
    |> wrap_noreply(state)
  end

  @impl true
  def handle_continue(continue, state) do
    continue
    |> state.module.handle_continue(state.inner)
    |> wrap_noreply(state)
  end

  @impl GenServer
  def terminate(reason, state) do
    state.module.terminate(reason, state.inner)
  end

  @impl true
  def code_change(old_vsn, state, extra) do
    case state.module.code_change(old_vsn, state.inner, extra) do
      {:ok, new_inner} -> {:ok, %{state | inner: new_inner}}
      {:error, reason} -> {:error, reason}
    end
  end

  # Helpers

  defp wrap_reply({:reply, reply, inner}, state), do: {:reply, reply, %{state | inner: inner}}

  defp wrap_reply({:reply, reply, inner, {:client_request, operation}}, state) do
    case client_request_impl(operation, nil, %{state | inner: inner}) do
      {:noreply, new_state} ->
        {:reply, reply, new_state}
    end
  end

  defp wrap_reply({:reply, reply, inner, extra}, state) do
    {:reply, reply, %{state | inner: inner}, extra}
  end

  defp wrap_reply({:stop, reason, reply, inner}, state),
    do: {:stop, reason, reply, %{state | inner: inner}}

  defp wrap_reply(noreply, _state), do: noreply

  defp wrap_noreply({:noreply, inner}, state), do: {:noreply, %{state | inner: inner}}

  defp wrap_noreply({:noreply, inner, {:client_request, from, operation}}, state),
    do: client_request_impl(operation, from, %{state | inner: inner})

  defp wrap_noreply({:noreply, inner, {:client_request, operation}}, state),
    do: client_request_impl(operation, nil, %{state | inner: inner})

  defp wrap_noreply({:noreply, inner, extra}, state),
    do: {:noreply, %{state | inner: inner}, extra}

  defp wrap_noreply({:stop, reason, inner}, state), do: {:stop, reason, %{state | inner: inner}}
  defp wrap_noreply(reply, _state), do: reply

  defp route_vsr_message(vsr_message, state) do
    case vsr_message do
      %ClientRequest{} -> client_request_impl(vsr_message, state)
      %Prepare{} -> prepare_impl(vsr_message, state)
      %PrepareOk{} -> prepare_ok_impl(vsr_message, state)
      %Commit{} -> commit_impl(vsr_message, state)
      %StartViewChange{} -> start_view_change_impl(vsr_message, state)
      %DoViewChange{} -> do_view_change_impl(vsr_message, state)
      %StartView{} -> start_view_impl(vsr_message, state)
      %GetState{} -> get_state_impl(vsr_message, state)
      %NewState{} -> new_state_impl(vsr_message, state)
      %Heartbeat{} -> heartbeat_impl(vsr_message, state)
    end
  end

  # §8 (correction): the durable state is written before any message is sent
  # (`send_to/3`, `broadcast/2`), and also whenever a callback changed it
  # without sending anything, so that a restart loses nothing.
  defp persist_changes(result, old_state) do
    case result do
      {:noreply, new_state} -> persist_if_changed(new_state, old_state)
      {:noreply, new_state, _} -> persist_if_changed(new_state, old_state)
      {:reply, _, new_state} -> persist_if_changed(new_state, old_state)
      {:reply, _, new_state, _} -> persist_if_changed(new_state, old_state)
      {:stop, _, _} -> :ok
      {:stop, _, _, _} -> :ok
    end

    result
  end

  defp persist_if_changed(%{status: :uninitialized}, _old_state), do: :ok

  defp persist_if_changed(new_state, old_state) do
    if Map.take(new_state, @durable_fields) != Map.take(old_state, @durable_fields),
      do: persist_durable_state(new_state)
  end

  @log_callbacks [
    log_append: 2,
    log_fetch: 2,
    log_get_all: 1,
    log_get_from: 2,
    log_length: 1,
    log_replace: 2,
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
