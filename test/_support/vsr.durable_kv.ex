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
    GenServer.call(server, {:client_request, {:write, key, value}})
  end

  @doc """
  Reads a value from the key-value store.
  """
  def read(server, key) do
    GenServer.call(server, {:client_request, {:read, key}})
  end

  def handle_call({:client_request, operation}, from, state) do
    {:noreply, state, {:client_request, from, operation}}
  end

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

  def persist_state(durable_state, state) do
    :ets.insert(state.table, {:durable, durable_state})
  end

  def load_state(state) do
    case :ets.lookup(state.table, :durable) do
      [{:durable, durable_state}] -> durable_state
      [] -> nil
    end
  end

  def log_append({table, entries}, entry), do: store_log(table, entries ++ [entry])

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

  def log_replace({table, _entries}, entries), do: store_log(table, entries)

  def log_clear({table, _entries}), do: store_log(table, [])

  defp store_log(table, entries) do
    :ets.insert(table, {:log, entries})
    {table, entries}
  end
end
