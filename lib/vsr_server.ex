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
                prepare_ok_count: %{},
                view_change_votes: %{},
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
            prepare_ok_count: %{
              optional({non_neg_integer(), non_neg_integer()}) => non_neg_integer()
            },
            view_change_votes: map(),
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

  @durable_fields [:view_number, :status, :last_normal_view, :commit_number]

  @settable_fields ~w[view_number op_number commit_number prepare_ok_count view_change_votes last_normal_view heartbeat_timer_ref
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

  # The state machine is an in-memory cache of the log: rebuild it.
  defp replay_committed(state) do
    state
    |> get_all_log_entries()
    |> Enum.take(state.commit_number)
    |> Enum.reduce(state, fn entry, acc ->
      {new_inner, _result} = acc.module.handle_commit(entry.operation, acc.inner)
      %{acc | inner: new_inner}
    end)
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

  defp process_new_client_request(state, operation, from, client_id, request_id) do
    # Emit telemetry event for client request start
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

    # Primary processes the operation (we are always primary in this function)
    new_state =
      state
      |> increment_op_number()
      |> append_to_log(operation, from)

    # Send prepare messages to all replicas
    prepare_msg = %Prepare{
      view: new_state.view_number,
      op_number: new_state.op_number,
      operation: operation,
      commit_number: new_state.commit_number,
      from: from,
      leader_id: new_state.node_id
    }

    # Emit telemetry for prepare broadcast
    Telemetry.execute(
      [:protocol, :prepare, :sent],
      new_state,
      %{count: MapSet.size(new_state.replicas)},
      %{}
    )

    broadcast(new_state, prepare_msg)

    # Store client info for deduplication if provided
    updated_state =
      if client_id && request_id do
        # We'll cache the result when the operation commits
        # Store with empty waiter list initially
        %{
          new_state
          | client_table: Map.put(new_state.client_table, client_id, {:processing, request_id, []})
        }
      else
        new_state
      end

    # Check for immediate commit (single node case)
    final_state = maybe_commit_operation(updated_state, updated_state.op_number)
    {:noreply, final_state}
  end

  defp prepare_impl(%Prepare{} = prepare, state) do
    # Emit telemetry for prepare received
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

    state = reset_primary_inactivity_timer(state)
    log_length = get_log_length(state)

    cond do
      prepare.view < state.view_number ->
        Logger.warning(
          "Received prepare with old view #{prepare.view}, current view #{state.view_number}"
        )

        {:noreply, state}

      prepare.view > state.view_number ->
        # Higher view received - adopt the new view and set status to normal
        Logger.info("Adopting higher view #{prepare.view}, previous view #{state.view_number}")

        # Clear old ACK counts when adopting higher view
        cleared_prepare_ok_count = clear_old_view_acks(state.prepare_ok_count, prepare.view)

        updated_state = %{
          state
          | view_number: prepare.view,
            status: :normal,
            prepare_ok_count: cleared_prepare_ok_count,
            view_change_votes: %{}
        }

        # Now process the prepare with the updated view
        prepare_impl(prepare, updated_state)

      prepare.op_number == log_length + 1 ->
        # Sequential operation - append to log
        entry = %LogEntry{
          view: prepare.view,
          op_number: prepare.op_number,
          operation: prepare.operation,
          sender_id: prepare.from
        }

        new_state =
          state
          |> append_log_entry(entry)
          |> Map.replace(:op_number, prepare.op_number)

        send_prepare_ok(new_state, prepare)
        {:noreply, new_state}

      prepare.op_number <= log_length ->
        # Check if existing log entry matches to detect conflicts
        case state.module.log_fetch(state.log, prepare.op_number) do
          {:ok, %LogEntry{view: view, operation: operation}}
          when view == prepare.view and operation == prepare.operation ->
            # Exact match - idempotent ACK
            send_prepare_ok(state, prepare)
            {:noreply, state}

          _ ->
            # Conflict detected - but avoid excessive state transfers
            # Only request state transfer if we're significantly behind
            if prepare.view > state.view_number or prepare.op_number - log_length > 5 do
              Logger.warning(
                "Significant log conflict at op #{prepare.op_number}: requesting state transfer"
              )

              primary_node = prepare.leader_id || primary(state)

              get_state_msg = %GetState{
                # Use leader's view, not our stale view
                view: prepare.view,
                op_number: state.op_number,
                sender: state.node_id
              }

              send_to(state, primary_node, get_state_msg)
              {:noreply, state}
            else
              # Minor conflict - accept the leader's version and continue
              Logger.debug(
                "Minor log conflict at op #{prepare.op_number}: accepting leader's version"
              )

              entry = %LogEntry{
                view: prepare.view,
                op_number: prepare.op_number,
                operation: prepare.operation,
                sender_id: prepare.from
              }

              new_state =
                state
                |> replace_log_entry_at(entry, prepare.op_number)
                |> Map.replace(:op_number, max(state.op_number, prepare.op_number))

              send_prepare_ok(new_state, prepare)
              {:noreply, new_state}
            end
        end

      prepare.op_number > log_length + 1 ->
        # Gap detected - ignore this prepare and let normal commit/catch-up handle it
        # This prevents excessive state transfers during normal operation
        Logger.debug(
          "Gap detected: received op #{prepare.op_number}, expected #{log_length + 1}, ignoring"
        )

        {:noreply, state}
    end
  end

  defp prepare_ok_impl(%PrepareOk{} = prepare_ok, state) do
    # Emit telemetry for prepare_ok received
    Telemetry.execute(
      [:protocol, :prepare_ok, :received],
      state,
      %{count: 1},
      %{
        prepare_ok_op_number: prepare_ok.op_number,
        from: prepare_ok.replica
      }
    )

    if primary?(state) and prepare_ok.view == state.view_number do
      new_state = increment_ok_count(state, prepare_ok.op_number)
      final_state = maybe_commit_operation(new_state, prepare_ok.op_number)
      {:noreply, final_state}
    else
      {:noreply, state}
    end
  end

  defp commit_impl(%Commit{} = commit, state) do
    # Emit telemetry for commit received
    Telemetry.execute(
      [:protocol, :commit, :received],
      state,
      %{count: 1},
      %{received_commit_number: commit.commit_number}
    )

    state = reset_primary_inactivity_timer(state)

    if commit.view == state.view_number and commit.commit_number > state.commit_number do
      new_state = apply_committed_operations(state, commit.commit_number)
      {:noreply, new_state}
    else
      {:noreply, state}
    end
  end

  defp get_state_impl(%GetState{} = get_state, state) do
    # Emit telemetry for state transfer request received
    Telemetry.execute(
      [:state_transfer, :request_received],
      state,
      %{count: 1},
      %{from: get_state.sender}
    )

    # Optimize state transfer by only sending what the requester actually needs
    # If they specify a starting op_number, send from there; otherwise send everything
    log_entries =
      case Map.get(get_state, :from_op_number) do
        nil ->
          # Legacy behavior - send everything (for compatibility)
          get_all_log_entries(state)

        from_op when is_integer(from_op) and from_op > 0 ->
          # Send only entries from the requested point onwards
          log_get_from(state, from_op)

        _ ->
          # Invalid from_op_number - send everything as fallback
          get_all_log_entries(state)
      end

    new_state_msg = %NewState{
      view: state.view_number,
      log: log_entries,
      op_number: state.op_number,
      commit_number: state.commit_number,
      state_machine_state: get_inner_state(state),
      leader_id: state.node_id
    }

    # Emit telemetry for snapshot sent
    Telemetry.execute(
      [:state_transfer, :snapshot_sent],
      state,
      %{count: 1, entries_count: length(log_entries)},
      %{to: get_state.sender}
    )

    send_to(state, get_state.sender, new_state_msg)
    {:noreply, state}
  end

  defp new_state_impl(%NewState{} = new_state, state) do
    # Emit telemetry for snapshot received
    Telemetry.execute(
      [:state_transfer, :snapshot_received],
      state,
      %{count: 1, entries_count: length(new_state.log)},
      %{from: new_state.leader_id}
    )

    # Only accept NewState from the legitimate leader for this view
    expected_leader = primary_for_view(new_state.view, state)

    if new_state.view >= state.view_number and new_state.leader_id == expected_leader do
      updated_state = %{
        state
        | view_number: new_state.view,
          op_number: new_state.op_number,
          commit_number: new_state.commit_number
      }

      # Replace log with entries from new_state
      final_state = replace_log(updated_state, new_state.log)

      # Update inner state
      final_state = set_inner_state(final_state, new_state.state_machine_state)

      # Apply committed operations for consistency (usually no-op since state is already applied)
      final_state = apply_committed_operations(final_state, final_state.commit_number)

      # Clear per-view counters after state transfer
      final_state = %{
        final_state
        | prepare_ok_count:
            clear_old_view_acks(final_state.prepare_ok_count, final_state.view_number),
          view_change_votes: %{}
      }

      {:noreply, final_state}
    else
      {:noreply, state}
    end
  end

  defp heartbeat_impl(heartbeat, state) do
    # Emit telemetry for heartbeat received
    Telemetry.execute(
      [:timer, :heartbeat_received],
      state,
      %{count: 1},
      %{
        heartbeat_view: heartbeat.view,
        from: heartbeat.leader_id
      }
    )

    # Only reset primary inactivity timer if heartbeat is from current view and correct leader
    if heartbeat.view == state.view_number and heartbeat.leader_id == primary(state) do
      new_state = reset_primary_inactivity_timer(state)
      {:noreply, new_state}
    else
      Logger.debug(
        "Ignoring heartbeat from view #{heartbeat.view} leader #{heartbeat.leader_id}, " <>
          "current view #{state.view_number} leader #{primary(state)}"
      )

      {:noreply, state}
    end
  end

  # View change implementations
  defp start_view_change_impl(%StartViewChange{} = start_view_change, state) do
    cond do
      start_view_change.view > state.view_number ->
      # If this node was primary, emit leadership span stop event
      if primary?(state) and state.leadership_span_context do
        Telemetry.execute(
          [:leadership, :stop],
          state,
          %{
            monotonic_time: System.monotonic_time(),
            duration: 0
          },
          %{
            telemetry_span_context: state.leadership_span_context
          }
        )
      end

      # Emit telemetry for view change start
      Telemetry.execute(
        [:view_change, :start],
        state,
        %{count: 1},
        %{
          old_view: state.view_number,
          new_view: start_view_change.view,
          old_status: state.status
        }
      )

      # Transition to view change status and clear old ACK counts
      cleared_prepare_ok_count =
        clear_old_view_acks(state.prepare_ok_count, start_view_change.view)

      new_state = %{
        state
        | status: :view_change,
          view_number: start_view_change.view,
          last_normal_view: state.view_number,
          prepare_ok_count: cleared_prepare_ok_count,
          leadership_span_context: nil
      }

      # Emit telemetry for status change
      Telemetry.execute(
        [:state, :status_change],
        state,
        %{count: 1},
        %{
          old_status: state.status,
          new_status: :view_change
        }
      )

      # Broadcast our own StartViewChange to all replicas (including back to sender)
      our_start_view_change = %StartViewChange{
        view: start_view_change.view,
        replica: state.node_id
      }

      broadcast(new_state, our_start_view_change)

      # Count the original StartViewChange vote
      existing_votes = Map.get(new_state.view_change_votes, start_view_change.view, [])

      updated_votes =
        if start_view_change.replica in existing_votes do
          existing_votes
        else
          [start_view_change.replica | existing_votes]
        end

      votes = Map.put(new_state.view_change_votes, start_view_change.view, updated_votes)
      new_state = %{new_state | view_change_votes: votes}

      vote_count = length(updated_votes)

      # Emit telemetry for vote received
      Telemetry.execute(
        [:view_change, :vote_received],
        state,
        %{vote_count: vote_count, required: div(state.cluster_size, 2) + 1},
        %{
          from: start_view_change.replica
        }
      )

      # Check if we have enough votes to send DoViewChange
      if vote_count > div(state.cluster_size, 2) and
           length(existing_votes) <= div(state.cluster_size, 2) do
        # Just reached quorum, send DO-VIEW-CHANGE to new primary
        new_primary = primary_for_view(start_view_change.view, state)

        do_view_change_msg = %DoViewChange{
          view: start_view_change.view,
          log: get_all_log_entries(state),
          last_normal_view: state.last_normal_view,
          op_number: state.op_number,
          commit_number: state.commit_number,
          from: state.node_id
        }

        # Emit telemetry for do_view_change sent
        Telemetry.execute(
          [:view_change, :do_view_change, :sent],
          state,
          %{count: 1},
          %{
            to: new_primary
          }
        )

        send_to(new_state, new_primary, do_view_change_msg)
      end

      {:noreply, new_state}

      start_view_change.view == state.view_number and state.status == :view_change ->
        # Already in view_change for this view, just count the vote
        existing_votes = Map.get(state.view_change_votes, start_view_change.view, [])

        updated_votes =
          if start_view_change.replica in existing_votes do
            existing_votes
          else
            [start_view_change.replica | existing_votes]
          end

        votes = Map.put(state.view_change_votes, start_view_change.view, updated_votes)
        new_state = %{state | view_change_votes: votes}

        vote_count = length(updated_votes)

        # Emit telemetry for vote received
        Telemetry.execute(
          [:view_change, :vote_received],
          state,
          %{vote_count: vote_count, required: div(state.cluster_size, 2) + 1},
          %{
            from: start_view_change.replica
          }
        )

        # Check if we just reached quorum
        if vote_count > div(state.cluster_size, 2) and
             length(existing_votes) <= div(state.cluster_size, 2) do
          # Just reached quorum, send DO-VIEW-CHANGE to new primary
          new_primary = primary_for_view(start_view_change.view, state)

          do_view_change_msg = %DoViewChange{
            view: start_view_change.view,
            log: get_all_log_entries(state),
            last_normal_view: state.last_normal_view,
            op_number: state.op_number,
            commit_number: state.commit_number,
            from: state.node_id
          }

          # Emit telemetry for do_view_change sent
          Telemetry.execute(
            [:view_change, :do_view_change, :sent],
            state,
            %{count: 1},
            %{
              to: new_primary
            }
          )

          send_to(new_state, new_primary, do_view_change_msg)
        end

        {:noreply, new_state}

      :else ->
        {:noreply, state}
    end
  end


  defp do_view_change_impl(%DoViewChange{} = do_view_change, state) do
    # Emit telemetry for do_view_change received
    Telemetry.execute(
      [:view_change, :do_view_change, :received],
      state,
      %{count: 1},
      %{
        from: do_view_change.from
      }
    )

    # Check if this node is the primary for the view in the DoViewChange message
    is_primary_for_view = state.node_id == primary_for_view(do_view_change.view, state)

    if is_primary_for_view and do_view_change.view == state.view_number and
         state.status == :view_change do
      # Collect DO-VIEW-CHANGE messages - we need majority before proceeding
      do_view_change_key = {:do_view_change, do_view_change.view}
      existing_messages = Map.get(state.view_change_votes, do_view_change_key, [])

      # Add this message if not already received from this replica
      # Store the complete message, not just the sender ID
      updated_messages =
        if Enum.any?(existing_messages, fn msg -> msg.from == do_view_change.from end) do
          existing_messages
        else
          [do_view_change | existing_messages]
        end

      new_votes = Map.put(state.view_change_votes, do_view_change_key, updated_messages)
      new_state = %{state | view_change_votes: new_votes}

      # Check if we have majority of DO-VIEW-CHANGE messages
      # Use cluster_size for quorum calculation, not connected replicas
      cluster_size = state.cluster_size

      # f + 1 DO-VIEW-CHANGEs from different replicas, the primary's own among
      # them (it sends its own to itself, so it is counted once).
      if length(updated_messages) > div(cluster_size, 2) and
           Enum.any?(updated_messages, &(&1.from == state.node_id)) do
        # VSR log selection: the message with the highest (last_normal_view, op_number)
        best_candidate =
          updated_messages
          |> Enum.map(fn msg ->
            %{
              last_normal_view: msg.last_normal_view,
              op_number: msg.op_number,
              commit_number: msg.commit_number,
              log: msg.log
            }
          end)
          |> Enum.max_by(fn candidate ->
            {candidate.last_normal_view, candidate.op_number}
          end)

        # Use the maximum commit_number across all candidates
        max_commit_number =
          updated_messages
          |> Enum.map(& &1.commit_number)
          |> Enum.max()

        # Clear old ACK counts for the new view
        cleared_prepare_ok_count =
          clear_old_view_acks(new_state.prepare_ok_count, state.view_number)

        # commit_number is advanced by apply_committed_operations, which
        # executes the operations it newly commits.
        merged_state = %{
          new_state
          | op_number: length(best_candidate.log),
            # Primary transitions to normal
            status: :normal,
            last_normal_view: state.view_number,
            prepare_ok_count: cleared_prepare_ok_count
        }

        # Replace log with merged entries
        updated_state = replace_log(merged_state, best_candidate.log)

        # Apply any newly committed operations after view change
        final_state = apply_committed_operations(updated_state, max_commit_number)

        # Send START-VIEW to all replicas
        start_view_msg = %StartView{
          view: state.view_number,
          log: get_all_log_entries(final_state),
          op_number: final_state.op_number,
          commit_number: final_state.commit_number
        }

        broadcast(final_state, start_view_msg)

        # Start heartbeat timer since this node is now the primary
        timer_updated_state = start_heartbeat_timer(final_state)

        {:noreply, timer_updated_state}
      else
        {:noreply, new_state}
      end
    else
      {:noreply, state}
    end
  end

  # §6.4: accepted only from another replica, for a later view, or for the
  # current one while still in view-change.
  defp start_view_impl(%StartView{} = start_view, state) do
    if primary_for_view(start_view.view, state) != state.node_id and
         (start_view.view > state.view_number or
            (start_view.view == state.view_number and state.status == :view_change)) do
      # Emit telemetry for view change complete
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

      # Update state with new view information and clear old ACK counts
      cleared_prepare_ok_count = clear_old_view_acks(state.prepare_ok_count, start_view.view)

      # commit_number is left for apply_committed_operations to advance: it
      # never moves backwards (M2).
      new_state = %{
        state
        | view_number: start_view.view,
          status: :normal,
          last_normal_view: start_view.view,
          op_number: length(start_view.log),
          view_change_votes: %{},
          prepare_ok_count: cleared_prepare_ok_count
      }

      # Emit telemetry for view number change
      Telemetry.execute(
        [:state, :view_change],
        state,
        %{count: 1},
        %{
          old_view: state.view_number,
          new_view: start_view.view
        }
      )

      # Emit telemetry for status change
      Telemetry.execute(
        [:state, :status_change],
        state,
        %{count: 1},
        %{
          old_status: state.status,
          new_status: :normal
        }
      )

      # Replace log with start_view log
      updated_state = replace_log(new_state, start_view.log)

      # Apply any newly committed operations after view change
      final_state = apply_committed_operations(updated_state, start_view.commit_number)

      # Acknowledge the uncommitted suffix: one PREPARE-OK for the op-number
      # covers every earlier operation (§5.4).
      if final_state.commit_number < final_state.op_number do
        send_to(final_state, primary_for_view(start_view.view, final_state), %PrepareOk{
          view: start_view.view,
          op_number: final_state.op_number,
          replica: final_state.node_id
        })
      end

      # Reset primary inactivity timer since this node is now a follower
      timer_updated_state = reset_primary_inactivity_timer(final_state)

      {:noreply, timer_updated_state}
    else
      {:noreply, state}
    end
  end

  defp start_manual_view_change(state) do
    # Increment view and transition to view change status
    new_view = state.view_number + 1

    # Update state immediately to new view
    new_state = %{
      state
      | view_number: new_view,
        status: :view_change,
        last_normal_view: state.view_number
    }

    # Create and broadcast START-VIEW-CHANGE message
    start_view_change_msg = %StartViewChange{
      view: new_view,
      replica: state.node_id
    }

    # Send to all replicas
    broadcast(new_state, start_view_change_msg)

    # Also send to self to process it
    send(self(), {:"$vsr", start_view_change_msg})

    {:noreply, new_state}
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

  defp clear_old_view_acks(prepare_ok_count, current_view) do
    # Remove ACK counts from views older than current_view
    prepare_ok_count
    |> Enum.reject(fn {{view, _op_num}, _count} -> view < current_view end)
    |> Map.new()
  end

  defp primary?(state) do
    state.node_id == primary(state)
  end

  defp primary(%{status: :uninitialized}) do
    nil
  end

  defp primary(state) do
    primary_for_view(state.view_number, state)
  end

  defp quorum?(state) do
    # Count currently connected replicas (including self)
    # +1 for self
    connected_count = MapSet.size(state.replicas) + 1
    # Check if connected nodes form a majority of the total cluster
    connected_count > div(state.cluster_size, 2)
  end

  defp increment_op_number(state) do
    %{state | op_number: state.op_number + 1}
  end

  defp increment_ok_count(state, op_number) do
    # Key by {view, op_number} to prevent cross-view contamination
    key = {state.view_number, op_number}
    count = Map.get(state.prepare_ok_count, key, 0) + 1
    %{state | prepare_ok_count: Map.put(state.prepare_ok_count, key, count)}
  end

  defp maybe_commit_operation(state, op_number) do
    # Use {view, op_number} key for ACK counting
    key = {state.view_number, op_number}
    current_count = Map.get(state.prepare_ok_count, key, 0)

    # Note: removed quorum?(state) check - it was always true
    # Use cluster_size for consistent quorum calculation
    if current_count > div(state.cluster_size, 2) do
      # Emit telemetry for quorum reached
      Telemetry.execute(
        [:replication, :quorum_reached],
        state,
        %{count: 1, ack_count: current_count, required: div(state.cluster_size, 2) + 1},
        %{
          extra_op_number: op_number
        }
      )

      # Commit advancement: Safe to advance commit_number directly to op_number
      # since VSR's "append only at log_length + 1" rule ensures same majority
      # has accepted all operations ≤ op_number due to sequential ordering
      new_commit_number = max(state.commit_number, op_number)

      # Apply operations and send replies
      new_state = apply_committed_operations(state, new_commit_number)

      # Send commit messages
      commit_msg = %Commit{
        view: state.view_number,
        commit_number: new_commit_number
      }

      # Emit telemetry for commit sent
      Telemetry.execute(
        [:protocol, :commit, :sent],
        state,
        %{count: MapSet.size(state.replicas)},
        %{
          extra_commit_number: new_commit_number
        }
      )

      broadcast(new_state, commit_msg)

      # Clean up prepare_ok_count - remove committed operations
      cleaned_count =
        state.prepare_ok_count
        |> Enum.reject(fn {{_view, op_num}, _} -> op_num <= new_commit_number end)
        |> Map.new()

      %{new_state | prepare_ok_count: cleaned_count}
    else
      state
    end
  end

  defp apply_committed_operations(state, new_commit_number) do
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

          {new_inner, [{entry.op_number, result, entry.sender_id} | results_acc]}
        end)

      # Emit telemetry for commit number advancement
      Telemetry.execute(
        [:state, :commit_advance],
        state,
        %{operations_committed: new_commit_number - old_commit_number},
        %{
          old_commit_number: old_commit_number,
          new_commit_number: new_commit_number
        }
      )

      # Send client replies and update client_table with results for deduplication.
      # A REPLY is a message too: the new commit-number is durable first (§8).
      if primary?(state), do: persist_durable_state(%{state | commit_number: new_commit_number})

      updated_client_table =
        if primary?(state) do
          Enum.reduce(operation_results, state.client_table, fn {_op_num, result, sender_id},
                                                                client_table_acc ->
            # Extract client_id and request_id from sender_id if it's a map with deduplication info
            case sender_id do
              %{client_id: client_id, request_id: request_id}
              when not is_nil(client_id) and not is_nil(request_id) ->
                # Look up the current entry to check for waiters before caching
                case Map.get(client_table_acc, client_id) do
                  {:processing, ^request_id, waiters} ->
                    # Reply to all waiters before caching
                    Enum.each(waiters, fn waiter ->
                      state.module.send_reply(waiter, result, state.inner)
                    end)

                    # Also reply to the original sender
                    state.module.send_reply(sender_id, result, state.inner)

                    # Cache the result (without waiters)
                    Map.put(client_table_acc, client_id, {:cached, request_id, result})

                  _ ->
                    # No processing entry found (shouldn't happen, but handle gracefully)
                    # Reply to the original sender
                    state.module.send_reply(sender_id, result, state.inner)
                    Map.put(client_table_acc, client_id, {:cached, request_id, result})
                end

              _ ->
                # Not a deduplicated request, just send reply if there's a sender
                if sender_id do
                  state.module.send_reply(sender_id, result, state.inner)
                end

                client_table_acc
            end
          end)
        else
          state.client_table
        end

      %{
        state
        | commit_number: new_commit_number,
          inner: new_inner,
          client_table: updated_client_table
      }
    else
      state
    end
  end

  defp send_prepare_ok(state, prepare) do
    # Reply to the leader_id from the Prepare message, not computed primary
    leader_node = prepare.leader_id || primary(state)

    prepare_ok = %PrepareOk{
      view: prepare.view,
      op_number: prepare.op_number,
      replica: state.node_id
    }

    # Emit telemetry for prepare_ok sent
    Telemetry.execute(
      [:protocol, :prepare_ok, :sent],
      state,
      %{count: 1},
      %{
        extra_op_number: prepare.op_number,
        to: leader_node
      }
    )

    send_to(state, leader_node, prepare_ok)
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
  defp append_to_log(state, operation, from) do
    entry = %LogEntry{
      view: state.view_number,
      op_number: state.op_number,
      operation: operation,
      sender_id: from
    }

    append_log_entry(state, entry)
  end

  defp append_log_entry(state, entry) do
    new_log = log_append(state, entry)

    # Emit telemetry for log append
    Telemetry.execute(
      [:replication, :log_append],
      state,
      %{count: 1, log_length: get_log_length(%{state | log: new_log})},
      %{
        extra_op_number: entry.op_number
      }
    )

    # Initialize ACK count for this {view, op_number}
    key = {state.view_number, entry.op_number}
    new_prepare_ok_count = Map.put(state.prepare_ok_count, key, 1)
    %{state | log: new_log, prepare_ok_count: new_prepare_ok_count}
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

  defp replace_log_entry_at(state, entry, op_number) do
    # Replace the entry at a specific position
    current_entries = get_all_log_entries(state)

    updated_entries =
      current_entries
      |> Enum.map(fn existing_entry ->
        if existing_entry.op_number == op_number do
          entry
        else
          existing_entry
        end
      end)

    replace_log(state, updated_entries)
  end

  # Inner state management
  defp get_inner_state(state) do
    if function_exported?(state.module, :get_state, 1) do
      state.module.get_state(state.inner)
    else
      state.inner
    end
  end

  defp set_inner_state(state, new_inner_state) do
    if function_exported?(state.module, :set_state, 2) do
      new_inner = state.module.set_state(state.inner, new_inner_state)
      %{state | inner: new_inner}
    else
      %{state | inner: new_inner_state}
    end
  end

  # Timer management
  defp start_timers(state) do
    {heartbeat_ref, span_context} =
      if primary?(state) do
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
      if not primary?(state) do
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
      if not primary?(state) do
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
      if primary?(state) do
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

  def handle_info(:"$vsr_heartbeat_tick", state) do
    if primary?(state) do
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

  def handle_info(:"$vsr_primary_inactivity_timeout", state) do
    if not primary?(state) and state.status == :normal do
      # Emit telemetry for primary timeout
      Telemetry.execute(
        [:timer, :primary_timeout],
        state,
        %{count: 1},
        %{}
      )

      start_manual_view_change(state)
    else
      {:noreply, state}
    end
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
