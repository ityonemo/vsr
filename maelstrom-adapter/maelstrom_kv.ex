defmodule MaelstromKv do
  @moduledoc """
  Maelstrom-compatible Key-Value store with integrated VSR consensus and JSON protocol handling.

  This module combines the functionality of the old Maelstrom.Node and implements:
  - VSR consensus protocol for distributed consistency
  - Maelstrom JSON message protocol over STDIN/STDOUT
  - DETS-based durable log storage, and durable replica state (SPECIFICATION.md §8)
  - Key-value operations (read, write, cas)

  ## Client proxies

  A Maelstrom client sends each read, write or cas to some node and waits for
  that node to answer. The node hosts a `Vsr.Client` proxy (SPECIFICATION.md
  §5.7) for every Maelstrom client it hears from: the proxy sends REQUEST to
  the primary, re-sends to all replicas on timeout, and the node answers the
  Maelstrom client when the proxy's REPLY arrives.

  A proxy's client id is `[node_id, maelstrom_client, incarnation]`. The
  primary sends REPLY to that node (`Maelstrom.Message.ClientReply`) unless it
  is the node itself. The incarnation is fixed when the node process starts,
  so a restarted node's proxies are new clients and their request numbers
  start afresh without colliding with the old ones (§8.1).
  """

  use VsrServer
  require Logger

  # Maelstrom message types
  alias Maelstrom.Message
  alias Maelstrom.Message.Init
  alias Maelstrom.Message.Echo
  alias Maelstrom.Message.Read
  alias Maelstrom.Message.Write
  alias Maelstrom.Message.Cas
  alias Maelstrom.Message.ClientReply

  defstruct [
    :state_table,
    :incarnation,
    dets_root: ".",
    data: %{},
    proxies: %{},
    msg_id_counter: 0
  ]

  @type state :: %__MODULE__{
          state_table: atom() | nil,
          incarnation: integer(),
          proxies: %{String.t() => pid()},
          data: %{term() => term()},
          msg_id_counter: non_neg_integer(),
          dets_root: Path.t()
        }

  # Client API
  def start_link(opts \\ []) do
    VsrServer.start_link(__MODULE__, opts)
  end

  # VsrServer callbacks
  def init(opts) do
    dets_opts = Keyword.take(opts, [:dets_root])
    incarnation = System.system_time(:nanosecond)
    inner_state = struct!(__MODULE__, [incarnation: incarnation] ++ dets_opts)
    # Return VSR-compatible init tuple without a log.  Log will be set on init.
    {:ok, inner_state}
  end

  # Client API functions for Maelstrom protocol (convenience wrappers)
  def echo(server, echo_value, from, msg_id) do
    echo_msg = %Echo{echo: echo_value, msg_id: msg_id}

    from
    |> Message.new(VsrServer.node_id(server), echo_msg)
    |> then(&message(server, &1))
  end

  # VsrServer callback for sending VSR messages over Maelstrom network
  def send_vsr(dest_node_id, vsr_message, _inner_state) do
    # Get the current node ID from VSR server
    current_node_id = VsrServer.node_id()

    # Create Maelstrom message with VSR message as body
    # VSR messages already implement JSON.Encoder, so they can be directly encoded

    current_node_id
    |> Message.new(dest_node_id, vsr_message)
    |> JSON.encode!()
    |> tap(&Logger.debug("Sending VSR message: #{&1}"))
    |> IO.puts()
  end

  def read(server, key, from, msg_id) do
    read_msg = %Read{key: key, msg_id: msg_id}

    from
    |> Message.new(VsrServer.node_id(server), read_msg)
    |> then(&message(server, &1))
  end

  def write(server, key, value, from, msg_id) do
    write_msg = %Write{key: key, value: value, msg_id: msg_id}

    from
    |> Message.new(VsrServer.node_id(server), write_msg)
    |> then(&message(server, &1))
  end

  def cas(server, key, from_value, to_value, from, msg_id) do
    cas_msg = %Cas{key: key, from: from_value, to: to_value, msg_id: msg_id}

    from
    |> Message.new(VsrServer.node_id(server), cas_msg)
    |> then(&message(server, &1))
  end

  # Direct maelstrom message handling
  def message(server \\ __MODULE__, message)

  def message(server, message) when is_binary(message) do
    message
    |> JSON.decode!()
    |> Message.from_json_map()
    |> then(&message(server, &1))
  end

  def message(server, message) do
    Logger.debug("Node Received message: #{JSON.encode!(message)}")

    server
    |> GenServer.call({:message, message}, 20_000)
    |> tap(&Logger.debug("Node Processed message: #{inspect(&1)}"))
  end

  # Maelstrom message handlers (integrated from Maelstrom.Node)

  defp do_init(%{node_id: node_id, node_ids: node_ids}, _from, state) do
    Logger.info("Initializing Maelstrom node #{node_id} with cluster: #{inspect(node_ids)}")

    # Initialize VSR cluster with the provided node list
    # Calculate other replicas (excluding self)
    other_replicas = Enum.reject(node_ids, &(&1 == node_id))
    cluster_size = length(node_ids)
    VsrServer.set_cluster(self(), node_id, other_replicas, cluster_size)

    # Open or create DETS table
    table_name = String.to_atom("maelstrom_log_#{node_id}")
    dets_file = Path.join(state.dets_root, "#{node_id}.dets")
    {:ok, log} = :dets.open_file(table_name, file: String.to_charlist(dets_file))

    # Open or create the DETS table for the durable replica state (§8)
    state_table_name = String.to_atom("maelstrom_state_#{node_id}")
    state_file = Path.join(state.dets_root, "#{node_id}_state.dets")

    {:ok, state_table} =
      :dets.open_file(state_table_name, file: String.to_charlist(state_file))

    # The log is set after the state table, so that VsrServer can restore from it
    VsrServer.set_log(self(), log)

    {:reply, :ok, %{state | state_table: state_table}}
  end

  defp do_echo(%{msg_id: msg_id} = echo, _from, state) do
    Logger.debug("Echoing message #{msg_id} with content: #{echo}")
    new_msg_id = state.msg_id_counter + 1
    {:reply, %{msg_id: new_msg_id}, %{state | msg_id_counter: new_msg_id}}
  end

  # The node's proxy for a Maelstrom client sends the request; a task waits
  # for its REPLY, so the replica is not blocked meanwhile.
  defp proxy_request(operation, maelstrom_client, from, state) do
    {proxy, state} = fetch_proxy(maelstrom_client, state)
    Task.start(fn -> GenServer.reply(from, Vsr.Client.request(proxy, operation)) end)
    {:noreply, state}
  end

  defp fetch_proxy(maelstrom_client, state) do
    case Map.fetch(state.proxies, maelstrom_client) do
      {:ok, proxy} ->
        {proxy, state}

      :error ->
        node_id = VsrServer.node_id()
        replica = self()

        {:ok, proxy} =
          Vsr.Client.start_link(
            replicas: VsrServer.configuration(),
            client_id: [node_id, maelstrom_client, state.incarnation],
            # The incarnation makes the id new each time the node starts, so
            # there is no earlier request number to recover (§8.1).
            recover: false,
            send: &send_request(&1, &2, node_id, replica)
          )

        {proxy, %{state | proxies: Map.put(state.proxies, maelstrom_client, proxy)}}
    end
  end

  defp send_request(node_id, request, node_id, replica), do: VsrServer.vsr_send(replica, request)

  defp send_request(dest_node_id, request, node_id, _replica) do
    node_id
    |> Message.new(dest_node_id, request)
    |> JSON.encode!()
    |> IO.puts()
  end

  defp do_read(%{key: key}, maelstrom_client, from, state),
    do: proxy_request(["read", key], maelstrom_client, from, state)

  defp do_write(%{key: key, value: value}, maelstrom_client, from, state),
    do: proxy_request(["write", key, value], maelstrom_client, from, state)

  defp do_cas(%{key: key, from: cas_from, to: to}, maelstrom_client, from, state),
    do: proxy_request(["cas", key, cas_from, to], maelstrom_client, from, state)

  defp do_client_reply(%ClientReply{client_id: client_id} = client_reply, _from, state) do
    deliver_reply(client_id, client_reply.message, state)
    {:reply, :ok, state}
  end

  # A REPLY for a proxy of an earlier incarnation of this node has no proxy to go to.
  defp deliver_reply([_node_id, maelstrom_client, incarnation], reply, state) do
    with ^incarnation <- state.incarnation,
         {:ok, proxy} <- Map.fetch(state.proxies, maelstrom_client) do
      send(proxy, {:"$vsr_reply", reply})
    end
  end

  defp read_impl(key, state) do
    value = Map.get(state.data, key)
    result = if value, do: {:ok, value}, else: {:error, :not_found}
    {state, result}
  end

  defp write_impl(key, value, state) do
    new_data = Map.put(state.data, key, value)
    new_state = %{state | data: new_data}
    {new_state, :ok}
  end

  defp cas_impl(key, from_value, to_value, state) do
    current_value = Map.get(state.data, key)

    if current_value == from_value do
      new_data = Map.put(state.data, key, to_value)
      new_state = %{state | data: new_data}
      {new_state, :ok}
    else
      # CAS failed - precondition not met
      {state, {:error, :precondition_failed}}
    end
  end

  # Messages for a client go to the node hosting its proxy.
  def send_reply([node_id | _] = client_id, reply, state) do
    if node_id == VsrServer.node_id() do
      deliver_reply(client_id, reply, state)
    else
      VsrServer.node_id()
      |> Message.new(node_id, %ClientReply{client_id: client_id, message: reply})
      |> JSON.encode!()
      |> IO.puts()
    end
  end

  def get_state(state), do: state.data

  def set_state(state, data), do: %{state | data: data}

  # Required log callback implementations for DETS storage
  # Durable replica state (SPECIFICATION.md §8). Without a state table (a node
  # set up directly, not through an init message) nothing is durable.
  def persist_state(_durable_state, %{state_table: nil}), do: :ok

  def persist_state(durable_state, %{state_table: state_table}) do
    case :dets.lookup(state_table, :durable) do
      [{:durable, ^durable_state}] ->
        :ok

      _ ->
        :ok = :dets.insert(state_table, {:durable, durable_state})
        :ok = :dets.sync(state_table)
    end
  end

  def load_state(%{state_table: nil}), do: nil

  def load_state(%{state_table: state_table}) do
    case :dets.lookup(state_table, :durable) do
      [{:durable, durable_state}] -> durable_state
      [] -> nil
    end
  end

  def log_append(log, entry) do
    table_name = log
    :ok = :dets.insert(table_name, {entry.op_number, entry})
    :ok = :dets.sync(table_name)
    log
  end

  def log_fetch(log, op_number) do
    case :dets.lookup(log, op_number) do
      [{^op_number, entry}] -> {:ok, entry}
      [] -> {:error, :not_found}
    end
  end

  def log_get_all(log) do
    :dets.select(log, [{{:"$1", :"$2"}, [], [:"$2"]}])
  end

  def log_get_from(log, op_number) do
    :dets.select(log, [
      {{:"$1", :"$2"}, [{:>=, {:map_get, :op_number, :"$2"}, op_number}], [:"$2"]}
    ])
  end

  def log_length(log), do: :dets.info(log, :size)

  def log_replace(log, entries) do
    Logger.debug("Replacing log entries: #{inspect(entries)}")

    Enum.each(entries, fn entry ->
      :ok = :dets.insert(log, {entry.op_number, entry})
    end)

    :ok = :dets.sync(log)
    log
  end

  def log_clear(log) do
    :ok = :dets.delete_all_objects(log)
    :ok = :dets.sync(log)
    log
  end

  ## ROUTER

  # VSR commit handler for Maelstrom operations
  def handle_commit(["read", key], state), do: read_impl(key, state)
  def handle_commit(["write", key, value], state), do: write_impl(key, value, state)

  def handle_commit(["cas", key, from_value, to_value], state),
    do: cas_impl(key, from_value, to_value, state)

  # No other commit messages are acknowledged.

  # Handle Maelstrom JSON protocol messages
  def handle_call({:message, message}, from, state) do
    Logger.debug("Received Maelstrom message: #{JSON.encode!(message)}")

    case message.body do
      %Init{} = init ->
        do_init(init, from, state)

      %Echo{} = echo ->
        do_echo(echo, from, state)

      %Read{} = read ->
        do_read(read, message.src, from, state)

      %Write{} = write ->
        do_write(write, message.src, from, state)

      %Cas{} = cas ->
        do_cas(cas, message.src, from, state)

      %ClientReply{} = client_reply ->
        do_client_reply(client_reply, from, state)
    end
  end
end
