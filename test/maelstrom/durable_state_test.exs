defmodule Maelstrom.DurableStateTest do
  @moduledoc """
  SPECIFICATION.md §8 (correction): a Maelstrom node keeps its replica state in
  DETS next to its log, and a restarted node carries on from it.
  """

  use ExUnit.Case, async: true

  alias Maelstrom.Message
  alias Maelstrom.Message.Init

  setup do
    unique_id = System.unique_integer([:positive])
    dets_root = Path.join(System.tmp_dir!(), "vsr_durable_state_#{unique_id}")
    File.mkdir_p!(dets_root)
    on_exit(fn -> File.rm_rf!(dets_root) end)
    {:ok, dets_root: dets_root, node_id: "d#{unique_id}"}
  end

  defp start_node(dets_root, node_id) do
    pid = start_supervised!({MaelstromKv, dets_root: dets_root})
    init = %Init{msg_id: 1, node_id: node_id, node_ids: [node_id]}
    MaelstromKv.message(pid, Message.new("c0", node_id, init))
    pid
  end

  @tag :maelstrom
  test "a restarted node carries on from its durable state", %{
    dets_root: dets_root,
    node_id: node_id
  } do
    pid = start_node(dets_root, node_id)
    assert :ok = MaelstromKv.write(pid, "k", "v", "c1", 2)
    assert :ok = stop_supervised(MaelstromKv)

    restarted = start_node(dets_root, node_id)

    dumped = VsrServer.dump(restarted)
    assert dumped.commit_number == 1
    assert dumped.op_number == 1
    assert {:ok, "v"} = MaelstromKv.read(restarted, "k", "c1", 3)
  end
end
