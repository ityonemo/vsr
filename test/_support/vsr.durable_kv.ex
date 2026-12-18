defmodule Vsr.DurableKv do
  @moduledoc """
  A test VSR server whose log and durable state live in a public ETS table
  owned by the test, so they survive a restart of the server process.

  Pass the table as the `:table` option.
  """

  use VsrServer

  defstruct [:table, data: %{}]

  @type t :: %__MODULE__{table: :ets.table(), data: %{term() => term()}}

  def start_link(opts) do
    VsrServer.start_link(__MODULE__, opts)
  end

  def init(opts) do
    table = Keyword.fetch!(opts, :table)

    entries =
      case :ets.lookup(table, :log) do
        [{:log, entries}] -> entries
        [] -> []
      end

    {:ok, {table, entries}, %__MODULE__{table: table}}
  end

  @doc """
  Writes a value to the key-value store.
  """
  def write(server, key, value) do
    request(server, {:write, key, value})
  end

  @doc """
  Reads a value from the key-value store.
  """
  def read(server, key) do
    request(server, {:read, key})
  end

  @doc """
  Runs `operation` through a fresh `Vsr.Client` that knows the configuration
  and current view of `replica`, and returns its result.
  """
  def request(replica, operation) do
    vsr = VsrServer.dump(replica)

    {:ok, client} =
      Vsr.Client.start(
        replicas: [vsr.node_id | MapSet.to_list(vsr.replicas)],
        view: vsr.view_number,
        send: &send_request(&1, &2, vsr.node_id, replica)
      )

    result = Vsr.Client.request(client, operation)
    Vsr.Client.stop(client)
    result
  end

  # `replica` need not be registered under its node id.
  defp send_request(node_id, request, node_id, replica), do: VsrServer.vsr_send(replica, request)

  defp send_request(node_id, request, _, _replica),
    do: Vsr.Client.send_to_process(node_id, request)

  def handle_call(:get_data, _from, state) do
    {:reply, state.data, state}
  end

  def handle_commit({:write, key, value}, state) do
    {%{state | data: Map.put(state.data, key, value)}, :ok}
  end

  def handle_commit({:read, key}, state) do
    {state, {:ok, Map.get(state.data, key)}}
  end

  def get_state(state), do: state.data

  def set_state(state, data), do: %{state | data: data}

  # One insert of both objects, which ETS makes atomic.
  def persist({table, entries}, durable_state, log_write, _state) do
    new_entries = write_log(entries, log_write)
    :ets.insert(table, [{:durable, durable_state}, {:log, new_entries}])
    {table, new_entries}
  end

  def load_state(state) do
    case :ets.lookup(state.table, :durable) do
      [{:durable, durable_state}] -> durable_state
      [] -> nil
    end
  end

  def log_fetch({_table, entries}, op_number) do
    case Enum.find(entries, &(&1.op_number == op_number)) do
      nil -> {:error, :not_found}
      entry -> {:ok, entry}
    end
  end

  def log_get_all({_table, entries}), do: entries

  def log_get_from({_table, entries}, op_number) do
    Enum.filter(entries, &(&1.op_number >= op_number))
  end

  def log_length({_table, entries}), do: length(entries)

  def log_clear({table, _entries}), do: store_log(table, [])

  defp write_log(entries, nil), do: entries
  defp write_log(entries, {:append, appended}), do: entries ++ appended
  defp write_log(_entries, {:replace, replacement}), do: replacement

  defp store_log(table, entries) do
    :ets.insert(table, {:log, entries})
    {table, entries}
  end
end
