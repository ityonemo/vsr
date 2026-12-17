defmodule Vsr.ClientTest do
  @moduledoc """
  The client proxy (SPECIFICATION.md §5.7) and client recovery (§8.1).
  """

  use ExUnit.Case, async: true

  alias Vsr.Message.GetRequestNumber
  alias Vsr.Message.Reply
  alias Vsr.Message.Request
  alias Vsr.Message.RequestNumber

  setup do
    unique_id = System.unique_integer([:positive])
    node_ids = for n <- 1..3, do: :"client_test_#{n}_#{unique_id}"

    replicas =
      for node_id <- node_ids do
        start_supervised!(
          {Vsr.ListKv,
           node_id: node_id, cluster_size: 3, replicas: node_ids -- [node_id], name: node_id},
          id: node_id
        )
      end

    {:ok, node_ids: node_ids, replicas: replicas}
  end

  test "a replica answers GetRequestNumber from its client table", %{replicas: [primary | _]} do
    VsrServer.vsr_send(primary, %Request{
      operation: {:write, "k", 1},
      client_id: self(),
      request_number: 3
    })

    assert_receive {:"$vsr_reply", %Reply{request_number: 3}}

    VsrServer.vsr_send(primary, %GetRequestNumber{client_id: self()})
    assert_receive {:"$vsr_reply", %RequestNumber{request_number: 3}}

    VsrServer.vsr_send(primary, %GetRequestNumber{client_id: :unknown_client})
    refute_received {:"$vsr_reply", %RequestNumber{request_number: 3}}
  end

  test "a replica answers 0 for a client it has no record of", %{replicas: [primary | _]} do
    VsrServer.vsr_send(primary, %GetRequestNumber{client_id: self()})
    assert_receive {:"$vsr_reply", %RequestNumber{request_number: 0}}
  end

  test "a client given a fixed id continues after a restart with its latest number plus 2", %{
    node_ids: node_ids,
    replicas: [primary | _]
  } do
    client_id = :"fixed_client_#{System.unique_integer([:positive])}"
    {:ok, client} = Vsr.Client.start(replicas: node_ids, client_id: client_id, name: client_id)
    assert :ok = Vsr.Client.request(client, {:write, "k", :a})
    assert :ok = Vsr.Client.request(client, {:write, "k", :b})
    # A client with a fixed id recovers even on its first start: the replicas
    # know nothing of it, so it numbers from 2.
    assert {3, _} = VsrServer.dump(primary).client_table[client_id]
    Vsr.Client.stop(client)

    # The same client, restarted. Without recovery its first request would be
    # number 1, which the primary drops as older than 3.
    {:ok, client} = Vsr.Client.start(replicas: node_ids, client_id: client_id, name: client_id)
    assert {:ok, :b} = Vsr.Client.request(client, {:read, "k"})
    assert {5, {:executed, {:ok, :b}}} = VsrServer.dump(primary).client_table[client_id]
    Vsr.Client.stop(client)
  end

  test "a recovering client waits for f + 1 answers before sending requests", %{
    node_ids: [first | _]
  } do
    # Only one of the three replicas is real, so only one answer arrives.
    unique_id = System.unique_integer([:positive])
    replicas = [first, :"absent_a_#{unique_id}", :"absent_b_#{unique_id}"]
    client_id = :"waiting_client_#{unique_id}"

    {:ok, client} =
      Vsr.Client.start(
        replicas: replicas,
        client_id: client_id,
        name: client_id,
        retry_interval: 50
      )

    assert {:timeout, _} = catch_exit(Vsr.Client.request(client, {:write, "k", :c}, 300))
    Vsr.Client.stop(client)
    assert VsrServer.dump(first).op_number == 0
  end

  test "a client whose primary is unreachable re-sends to every replica", %{
    node_ids: node_ids,
    replicas: [primary | _]
  } do
    # A client that believes the group is in view 1 sends first to the
    # primary of view 1, a backup, which ignores it; the re-send reaches the
    # primary of view 0.
    {:ok, client} = Vsr.Client.start(replicas: node_ids, view: 1, retry_interval: 50)
    assert :ok = Vsr.Client.request(client, {:write, "k", :d})
    Vsr.Client.stop(client)
    assert VsrServer.dump(primary).op_number == 1
  end
end
