defmodule ServerEffectsTest do
  @moduledoc """
  `VsrServer` carries out a step's effects in the order `Vsr.Replica.step/2`
  returns them: its one write to disk first, then its sends and replies. The
  proofs of the cluster (`Refine/Cluster.lean`) rest on this order, with a
  crash after any number of a step's effects.
  """

  use ExUnit.Case, async: true

  alias Vsr.Message.Prepare
  alias Vsr.Message.Reply
  alias Vsr.Message.Request

  defmodule Recorder do
    @moduledoc """
    A key-value service that reports each write, send and reply to a test
    process, in the order the server carries them out.
    """

    use VsrServer

    defstruct [:test, data: %{}]

    @doc "Starts a recording server."
    def start_link(opts), do: VsrServer.start_link(__MODULE__, opts)

    def init(opts), do: {:ok, [], %__MODULE__{test: Keyword.fetch!(opts, :test)}}

    def handle_commit({:write, key, value}, state),
      do: {%{state | data: Map.put(state.data, key, value)}, :ok}

    def persist(log, durable, log_write, state) do
      send(state.test, {:effect, {:persist, durable, log_write}})
      write_log(log, log_write)
    end

    def send_vsr(node_id, message, state),
      do: send(state.test, {:effect, {:send, node_id, message}})

    def send_reply(client_id, message, state),
      do: send(state.test, {:effect, {:reply, client_id, message}})

    def log_fetch(_log, _op_number), do: {:error, :not_found}
    def log_get_all(log), do: log
    def log_get_from(log, op_number), do: Enum.filter(log, &(&1.op_number >= op_number))
    def log_length(log), do: length(log)
    def log_clear(_log), do: []
    def get_state(state), do: state.data
    def set_state(state, data), do: %{state | data: data}

    defp write_log(log, nil), do: log
    defp write_log(log, {:append, entries}), do: log ++ entries
    defp write_log(_log, {:replace, entries}), do: entries
  end

  defp start_recorder(node_id, replicas) do
    start_supervised!(
      {Recorder,
       node_id: node_id,
       replicas: replicas,
       test: self(),
       heartbeat_interval: :infinity,
       primary_inactivity_timeout: :infinity},
      id: node_id
    )
  end

  # The effects the server carried out, in order, until `count` have come.
  defp effects(0), do: []

  defp effects(count) do
    assert_receive {:effect, effect}
    [effect | effects(count - 1)]
  end

  test "a primary writes the request it appends before it sends PREPARE" do
    pid = start_recorder(:a_primary, [:b_backup, :c_backup])
    request = %Request{operation: {:write, :key, 1}, client_id: :client, request_number: 1}

    VsrServer.vsr_send(pid, request)

    assert [
             {:persist, _durable, {:append, [_entry]}},
             {:send, _, %Prepare{}},
             {:send, _, %Prepare{}}
           ] =
             effects(3)
  end

  test "a primary alone writes the request and its commit in one write, before it replies" do
    pid = start_recorder(:a_alone, [])
    request = %Request{operation: {:write, :key, 1}, client_id: :client, request_number: 1}

    VsrServer.vsr_send(pid, request)

    assert [
             {:persist, %{commit_number: 1}, {:append, [_entry]}},
             {:reply, :client, %Reply{request_number: 1, result: :ok}}
           ] = effects(2)

    refute_receive {:effect, _}
  end
end
