defmodule SetClusterTest do
  @moduledoc """
  The replica of a VSR server starts once the server has both its cluster
  and its log, and both are set once: membership changes only through the
  paper's reconfiguration protocol, which VSR does not implement.
  """

  use ExUnit.Case, async: true

  setup do
    unique_id = System.unique_integer([:positive])
    {:ok, node_id: :"set_cluster_node_#{unique_id}", unique_id: unique_id}
  end

  test "set_cluster starts the replica of a server that has its log", %{
    node_id: node_id,
    unique_id: unique_id
  } do
    # ListKv has its log at init; without a cluster the replica waits.
    pid = start_supervised!({Vsr.ListKv, name: node_id}, id: node_id)
    assert VsrServer.dump(pid).status == :uninitialized

    node2_id = :"set_cluster_node2_#{unique_id}"
    node3_id = :"set_cluster_node3_#{unique_id}"
    assert :ok = VsrServer.set_cluster(pid, node_id, [node2_id, node3_id])

    started = VsrServer.dump(pid)
    assert started.status == :normal
    assert started.cluster_size == 3
    assert started.replicas == MapSet.new([node2_id, node3_id])
  end

  test "setting the cluster of a server that has one crashes it", %{node_id: node_id} do
    pid =
      start_supervised!(
        Supervisor.child_spec({Vsr.ListKv, node_id: node_id, replicas: [], cluster_size: 1},
          id: node_id,
          restart: :temporary
        )
      )

    ref = Process.monitor(pid)
    assert :ok = VsrServer.set_cluster(pid, node_id, [:another_node])

    assert_receive {:DOWN, ^ref, :process, ^pid, {%ArgumentError{}, _stacktrace}}
  end

  test "setting the log of a server that has one crashes it", %{node_id: node_id} do
    pid =
      start_supervised!(
        Supervisor.child_spec({Vsr.ListKv, node_id: node_id, replicas: [], cluster_size: 1},
          id: node_id,
          restart: :temporary
        )
      )

    ref = Process.monitor(pid)
    assert :ok = VsrServer.set_log(pid, [])

    assert_receive {:DOWN, ^ref, :process, ^pid, {%ArgumentError{}, _stacktrace}}
  end
end
