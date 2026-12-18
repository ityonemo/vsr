defmodule AtomicWriteTest do
  @moduledoc """
  SPECIFICATION.md §8 (correction): a replica writes its state to disk before
  it sends anything. The durable state and the log reach the disk in one
  write: a crash between a log write and a durable-state write would restart
  a replica with a log from one step and a view from another.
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

  # The persist effects that write to the log. Others repeat a durable state
  # already written, which VsrServer skips.
  defp log_writes(effects),
    do: Enum.filter(effects, &match?({:persist, _, write} when write != nil, &1))

  defp before_sends?(effects) do
    {before, _} = Enum.split_while(effects, &(not match?({:send, _, _}, &1)))
    log_writes(before) == log_writes(effects)
  end

  test "a backup installing a START-VIEW writes its log and its view together" do
    log = [entry(1, :a), entry(2, :b)]
    start_view = %StartView{view: 1, log: log, op_number: 2, commit_number: 0}

    {stepped, effects} = Replica.step(replica("n2"), start_view)

    assert [{:persist, durable, {:replace, ^log}}] = log_writes(effects)
    assert %{view_number: 1, status: :normal, last_normal_view: 1} = durable
    assert before_sends?(effects)
    assert Enum.any?(effects, &match?({:send, "n1", %PrepareOk{view: 1, op_number: 2}}, &1))
    assert stepped.log == log
  end

  test "a primary writes the request it appends before it sends PREPARE" do
    request = %Request{operation: :a, client_id: :client, request_number: 1}

    {_stepped, effects} = Replica.step(replica("n0"), request)

    assert [{:persist, _durable, {:append, [%LogEntry{op_number: 1, operation: :a}]}}] =
             log_writes(effects)

    assert before_sends?(effects)
  end
end
