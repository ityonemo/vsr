defmodule AtomicWriteTest do
  @moduledoc """
  SPECIFICATION.md §8 (correction): a replica writes the outcome of a step to
  disk before any of the step's effects. The durable state and the log reach
  the disk in one write, the step's first effect: a crash part way through
  the effects restarts the replica as the step left it.
  """

  use ExUnit.Case, async: true

  alias Vsr.LogEntry
  alias Vsr.Message.PrepareOk
  alias Vsr.Message.Request
  alias Vsr.Message.StartView
  alias Vsr.Replica

  @replicas ["n0", "n1", "n2"]

  defp replica(node_id), do: Replica.new(Vsr.ListKv, {node_id, @replicas, nil}, [])

  defp entry(op_number, operation) do
    %LogEntry{
      view: 1,
      op_number: op_number,
      operation: operation,
      client_id: :client,
      request_number: op_number
    }
  end

  # The log a disk holding `log` holds after the write.
  defp written(log, nil), do: log
  defp written(log, {:append, entries}), do: log ++ entries
  defp written(_log, {:replace, entries}), do: entries

  test "a backup installing a START-VIEW writes its log and its view together, first" do
    log = [entry(1, :a), entry(2, :b)]
    start_view = %StartView{view: 1, log: log, op_number: 2, commit_number: 0}
    replica = replica("n2")

    {stepped, [{:persist, durable, write} | rest]} = Replica.step(replica, start_view)

    assert written(replica.log, write) == log
    assert %{view_number: 1, status: :normal, last_normal_view: 1} = durable
    refute Enum.any?(rest, &match?({:persist, _, _}, &1))
    assert Enum.any?(rest, &match?({:send, "n1", %PrepareOk{view: 1, op_number: 2}}, &1))
    assert stepped.log == log
  end

  test "a primary writes the request it appends before it sends PREPARE" do
    request = %Request{operation: :a, client_id: :client, request_number: 1}

    {_stepped, [{:persist, _durable, write} | rest]} = Replica.step(replica("n0"), request)

    assert {:append, [%LogEntry{op_number: 1, operation: :a}]} = write
    refute Enum.any?(rest, &match?({:persist, _, _}, &1))
  end

  test "a primary that replaces part of its log writes all of it" do
    log = [entry(1, :a), entry(2, :b)]
    shorter = [entry(1, :c)]
    replica = Replica.restore(replica("n2"), log, nil)
    start_view = %StartView{view: 1, log: shorter, op_number: 1, commit_number: 0}

    {stepped, [{:persist, _durable, write} | _rest]} = Replica.step(replica, start_view)

    assert {:replace, ^shorter} = write
    assert written(log, write) == stepped.log
  end
end
