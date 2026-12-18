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
    * `:law_disk` — what `persist/4` last wrote, the durable state and the
      log together, as `{durable_state, log}`: one value, so one write.
      `load_state/1` and `init/1` read it back after a restart
    * `:law_peers` — the peer map, which is configuration
    * `:law_waiters` — the clients waiting for a REPLY from this replica

  ## Clients

  A Lynx client cannot receive messages other than call replies, so this
  module is the clients' transport. `request/3` calls a replica, which sends
  the REQUEST to itself as a VSR message and records the caller. When the
  replica, as primary, sends a REPLY to that client, `send_reply/3` answers
  the call. A replica that is not the primary ignores the REQUEST, so the
  call is never answered. `request_number/2` does the same for
  GET-REQUEST-NUMBER, which every replica answers.
  """

  use VsrServer

  alias Vsr.Message.GetRequestNumber
  alias Vsr.Message.Reply
  alias Vsr.Message.Request
  alias Vsr.Message.RequestNumber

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
  Sends GET-REQUEST-NUMBER for `client_id` to a replica and returns its
  answer, a `Vsr.Message.RequestNumber`.
  """
  def request_number(server, client_id),
    do: GenServer.call(server, {:law_get_request_number, client_id}, :infinity)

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
    {:ok, disk_log(Process.get(:law_disk)), %__MODULE__{peers: peers}}
  end

  def handle_call({:install_peers, peers}, _from, state) do
    Process.put(:law_peers, peers)
    {:reply, :ok, %{state | peers: peers}}
  end

  def handle_call({:law_request, request}, from, state),
    do: wait(request.client_id, {:reply, request.request_number}, from, request, state)

  def handle_call({:law_get_request_number, client_id}, from, state),
    do: wait(client_id, :request_number, from, %GetRequestNumber{client_id: client_id}, state)

  def handle_commit(operation, state) do
    {data, result} = apply_operation(state.data, operation)
    {%{state | data: data}, result}
  end

  def send_vsr(node_id, message, state) do
    Process.put(:law_outbox, [{node_id, message} | Process.get(:law_outbox, [])])
    send(:maps.get(node_id, state.peers), {:"$vsr", message})
  end

  def persist(log, durable, log_write, _state) do
    new_log = write_log(log, log_write)
    Process.put(:law_disk, {durable, new_log})
    new_log
  end

  def load_state(_state), do: disk_durable(Process.get(:law_disk))

  defp disk_durable(nil), do: nil
  defp disk_durable({durable, _log}), do: durable

  defp disk_log(nil), do: []
  defp disk_log({_durable, log}), do: log

  defp write_log(log, nil), do: log
  defp write_log(log, {:append, entries}), do: log ++ entries
  defp write_log(_log, {:replace, entries}), do: entries

  def send_reply(client_id, message, _vsr_state) do
    waiters = answer(Process.get(:law_waiters, []), client_id, awaited(message), message)
    Process.put(:law_waiters, waiters)
  end

  defp wait(client_id, awaited, from, message, state) do
    Process.put(:law_waiters, [{client_id, awaited, from} | Process.get(:law_waiters, [])])
    send(self(), {:"$vsr", message})
    {:noreply, state}
  end

  defp awaited(%Reply{request_number: request_number}), do: {:reply, request_number}
  defp awaited(%RequestNumber{}), do: :request_number

  defp answer([], _client_id, _awaited, _message), do: []

  defp answer([{client_id, awaited, from} | rest], client_id, awaited, message) do
    GenServer.reply(from, message)
    answer(rest, client_id, awaited, message)
  end

  defp answer([waiter | rest], client_id, awaited, message),
    do: [waiter | answer(rest, client_id, awaited, message)]

  def get_state(state), do: state.data
  def set_state(state, data), do: %{state | data: data}

  def log_fetch([], _op_number), do: {:error, :not_found}
  def log_fetch([%{op_number: op_number} = entry | _], op_number), do: {:ok, entry}
  def log_fetch([_ | rest], op_number), do: log_fetch(rest, op_number)

  def log_get_all(log), do: log

  def log_get_from([], _op_number), do: []

  def log_get_from([entry | rest], op_number) when entry.op_number >= op_number,
    do: [entry | log_get_from(rest, op_number)]

  def log_get_from([_ | rest], op_number), do: log_get_from(rest, op_number)
  def log_length(log), do: length(log)
  def log_clear(_log), do: []
end
