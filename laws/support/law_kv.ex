defmodule Vsr.LawKv do
  @moduledoc """
  A key-value service on `VsrServer`, for the formal-verification laws in
  `laws/`.

  It differs from `Vsr.ListKv` only in how replicas address each other. In a
  Lynx server law the servers are started by the law and cannot learn each
  other's pids at init. So node ids are atoms (`:r0`, `:r1`, ...), which
  can be sorted to choose the primary (Lynx does not allow ordering pids),
  and `send_vsr/3` looks the destination's pid up in a peer map that clients
  install with `install_peers/2` before they send any request.

  The log is an in-memory list (CONFORMANCE.md §0.2, "Durability").

  ## What the laws observe

  The process dictionary keeps what a crash does not lose, and what the
  refinement check (`Vsr.Laws.RefinedServer`) reads:

    * `:law_outbox` — the messages sent during the current callback, as
      `{to, message}`, which `send_vsr/3` records
    * `:law_disk` — the state last written with `persist_state/2`, which
      `load_state/1` reads back after a restart
    * `:law_log` — the log, durable by substitution, which `init/1` starts
      from after a restart
    * `:law_peers` — the peer map, which is configuration
    * `:law_waiters` — the clients waiting for a REPLY from this replica

  ## Clients

  A Lynx client cannot receive messages other than call replies, so this
  module is the clients' transport. `request/3` calls a replica, which sends
  the REQUEST to itself as a VSR message and records the caller. When the
  replica, as primary, sends a REPLY to that client, `send_reply/3` answers
  the call. A replica that is not the primary ignores the REQUEST, so the
  call is never answered.
  """

  use VsrServer

  alias Vsr.Message.Request

  defstruct data: %{}, peers: %{}

  @type t :: %__MODULE__{data: map(), peers: %{atom() => pid()}}

  @doc """
  Installs the map from node id to pid. Synchronous, so that once it returns
  the replica can address every other replica.
  """
  def install_peers(server, peers), do: GenServer.call(server, {:install_peers, peers}, :infinity)

  @doc """
  Sends REQUEST to a replica and waits for its REPLY, by default
  indefinitely.
  """
  def request(server, %Request{} = request, timeout \\ :infinity),
    do: GenServer.call(server, {:law_request, request}, timeout)

  @doc """
  The sequential specification of the service: applies one operation to the
  data and returns the new data and the result.
  """
  def apply_operation(data, {:read, key}), do: {data, {:ok, :maps.get(key, data, nil)}}
  def apply_operation(data, {:write, key, value}), do: {:maps.put(key, value, data), :ok}

  def apply_operation(data, {:cas, key, from, to}) do
    if :maps.get(key, data, nil) == from,
      do: {:maps.put(key, to, data), :ok},
      else: {data, {:error, :cas_failed}}
  end

  # VsrServer callbacks
  #
  # The callbacks use `:maps` and plain recursion rather than `Map` and `Enum`.
  # Lynx resolves the function values that `Enum` invokes to every dynamically
  # called function, these callbacks included, so a callback that reached
  # `Enum` would make the two modules depend on each other, which Lynx cannot
  # translate.

  def init(_opts) do
    peers = Process.get(:law_peers, %{})
    {:ok, Process.get(:law_log, []), %__MODULE__{peers: peers}}
  end

  def handle_call({:install_peers, peers}, _from, state) do
    Process.put(:law_peers, peers)
    {:reply, :ok, %{state | peers: peers}}
  end

  def handle_call({:law_request, request}, from, state) do
    waiter = {request.client_id, request.request_number, from}
    Process.put(:law_waiters, [waiter | Process.get(:law_waiters, [])])
    send(self(), {:"$vsr", request})
    {:noreply, state}
  end

  def handle_commit(operation, state) do
    {data, result} = apply_operation(state.data, operation)
    {%{state | data: data}, result}
  end

  def send_vsr(node_id, message, state) do
    Process.put(:law_outbox, [{node_id, message} | Process.get(:law_outbox, [])])
    send(:maps.get(node_id, state.peers), {:"$vsr", message})
  end

  def persist_state(durable, _state), do: Process.put(:law_disk, durable)

  def load_state(_state), do: Process.get(:law_disk)

  def send_reply(client_id, reply, _vsr_state),
    do: Process.put(:law_waiters, answer(Process.get(:law_waiters, []), client_id, reply))

  defp answer([], _client_id, _reply), do: []

  defp answer([{client_id, request_number, from} | rest], client_id, reply)
       when request_number == reply.request_number do
    GenServer.reply(from, reply)
    answer(rest, client_id, reply)
  end

  defp answer([waiter | rest], client_id, reply), do: [waiter | answer(rest, client_id, reply)]

  def get_state(state), do: state.data
  def set_state(state, data), do: %{state | data: data}

  def log_append(log, entry), do: log ++ [entry]

  def log_fetch([], _op_number), do: {:error, :not_found}
  def log_fetch([%{op_number: op_number} = entry | _], op_number), do: {:ok, entry}
  def log_fetch([_ | rest], op_number), do: log_fetch(rest, op_number)

  def log_get_all(log), do: log

  def log_get_from([], _op_number), do: []

  def log_get_from([entry | rest], op_number) when entry.op_number >= op_number,
    do: [entry | log_get_from(rest, op_number)]

  def log_get_from([_ | rest], op_number), do: log_get_from(rest, op_number)
  def log_length(log), do: length(log)
  def log_replace(_log, entries), do: entries
  def log_clear(_log), do: []
end
