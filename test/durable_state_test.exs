defmodule DurableStateTest do
  @moduledoc """
  SPECIFICATION.md §8 (correction): a replica writes its state to disk before
  it sends anything, and restarts from it.
  """

  use ExUnit.Case, async: true

  alias Vsr.DurableKv

  setup do
    table = :ets.new(:durable_state_test, [:public, :set])
    opts = [cluster_size: 1, node_id: "n0", replicas: [], table: table]
    {:ok, table: table, opts: opts}
  end

  test "state is written before the replica replies", %{table: table, opts: opts} do
    server = start_supervised!({DurableKv, opts})

    assert :ok = DurableKv.write(server, "a", 1)

    assert [{:durable, durable}] = :ets.lookup(table, :durable)
    assert %{view_number: 0, status: :normal, last_normal_view: 0, commit_number: 1} = durable
  end

  test "a restarted replica carries on from its durable state", %{opts: opts} do
    server = start_supervised!({DurableKv, opts})
    assert :ok = DurableKv.write(server, "a", 1)
    assert :ok = DurableKv.write(server, "b", 2)
    assert :ok = stop_supervised(DurableKv)

    restarted = start_supervised!({DurableKv, opts})

    dumped = VsrServer.dump(restarted)
    assert dumped.commit_number == 2
    assert dumped.op_number == 2
    assert GenServer.call(restarted, :get_data) == %{"a" => 1, "b" => 2}
    assert {:ok, 1} = DurableKv.read(restarted, "a")
  end

  test "a replica without durable state starts fresh", %{opts: opts} do
    server = start_supervised!({DurableKv, opts})

    dumped = VsrServer.dump(server)
    assert dumped.commit_number == 0
    assert dumped.view_number == 0
  end
end
