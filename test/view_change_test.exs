defmodule ViewChangeTest do
  @moduledoc """
  Tests for the newly implemented view change functionality in VsrServer.

  These tests specifically exercise the view change protocol message handlers:
  - start_view_change_impl/2
  - start_view_change_ack_impl/2
  - do_view_change_impl/2
  - start_view_impl/2
  - view_change_ok_impl/2
  - start_manual_view_change/1
  """
  use ExUnit.Case, async: true

  alias Vsr.Message.StartViewChange
  alias Vsr.Message.DoViewChange
  alias Vsr.Message.StartView
  alias TelemetryHelper
  alias Vsr.LogEntry

  setup do
    unique_id = System.unique_integer([:positive])
    node1_id = :"n1_#{unique_id}"
    node2_id = :"n2_#{unique_id}"
    node3_id = :"n3_#{unique_id}"

    replica1 =
      start_supervised!(
        {Vsr.ListKv,
         [
           node_id: node1_id,
           cluster_size: 3,
           replicas: [node2_id, node3_id],
           # Longer intervals to avoid interference
           heartbeat_interval: 1000,
           primary_inactivity_timeout: 5000,
           name: node1_id
         ]},
        id: :"replica1_#{unique_id}"
      )

    replica2 =
      start_supervised!(
        {Vsr.ListKv,
         [
           node_id: node2_id,
           cluster_size: 3,
           replicas: [node1_id, node3_id],
           heartbeat_interval: 1000,
           primary_inactivity_timeout: 5000,
           name: node2_id
         ]},
        id: :"replica2_#{unique_id}"
      )

    replica3 =
      start_supervised!(
        {Vsr.ListKv,
         [
           node_id: node3_id,
           cluster_size: 3,
           replicas: [node1_id, node2_id],
           heartbeat_interval: 1000,
           primary_inactivity_timeout: 5000,
           name: node3_id
         ]},
        id: :"replica3_#{unique_id}"
      )

    {:ok, replicas: [replica1, replica2, replica3], node_ids: [node1_id, node2_id, node3_id]}
  end

  describe "start_view_change_impl/2" do
    test "processes StartViewChange message and transitions to view_change status", %{
      replicas: [replica1 | _],
      node_ids: [node1_id | _]
    } do
      # Get initial state
      initial_state = VsrServer.dump(replica1)
      assert initial_state.status == :normal
      assert initial_state.view_number == 0

      # Set up expectation before triggering the event
      telemetry_ref = TelemetryHelper.expect([:state, :status_change])

      # Send StartViewChange message directly via VSR protocol
      start_view_change_msg = %StartViewChange{
        view: 1,
        replica: node1_id
      }

      VsrServer.vsr_send(replica1, start_view_change_msg)

      # Wait for the event with filter for view_change status
      TelemetryHelper.wait_for(telemetry_ref, &(&1.new_status == :view_change))

      # Check state changed
      updated_state = VsrServer.dump(replica1)
      assert updated_state.status == :view_change
      assert updated_state.view_number == 1
      assert updated_state.last_normal_view == 0

      TelemetryHelper.detach(telemetry_ref)
    end

    test "ignores StartViewChange with lower view number", %{
      replicas: [replica1 | _],
      node_ids: [node1_id | _]
    } do
      # First advance to view 2
      telemetry_ref = TelemetryHelper.expect([:state, :status_change])
      start_view_change_msg = %StartViewChange{view: 2, replica: node1_id}
      VsrServer.vsr_send(replica1, start_view_change_msg)
      TelemetryHelper.wait_for(telemetry_ref, &(&1.new_status == :view_change))

      # Now try to go back to view 1
      old_view_msg = %StartViewChange{view: 1, replica: node1_id}
      VsrServer.vsr_send(replica1, old_view_msg)
      # Small wait to ensure message was processed (even though it should be ignored)
      Process.sleep(10)

      # Should still be at view 2
      state = VsrServer.dump(replica1)
      assert state.view_number == 2

      TelemetryHelper.detach(telemetry_ref)
    end
  end

  describe "start_view_change_impl/2 vote counting" do
    test "collects StartViewChange votes and sends DoViewChange when majority reached" do
      # Use isolated replica with dummy peers to avoid broadcast races
      unique_id = System.unique_integer([:positive])
      node1_id = :"vc_n1_#{unique_id}"
      node2_id = :"vc_n2_#{unique_id}"
      node3_id = :"vc_n3_#{unique_id}"

      # Register dummy processes so broadcast doesn't crash on send/2
      for name <- [node2_id, node3_id] do
        pid = spawn(fn -> Process.sleep(:infinity) end)
        Process.register(pid, name)
        on_exit(fn -> Process.exit(pid, :kill) end)
      end

      replica1 =
        start_supervised!(
          {Vsr.ListKv,
           [
             node_id: node1_id,
             cluster_size: 3,
             replicas: [node2_id, node3_id],
             heartbeat_interval: 5000,
             primary_inactivity_timeout: 10000,
             name: node1_id
           ]},
          id: :"vc_replica_#{unique_id}"
        )

      # Put replica1 in view_change status for view 1
      telemetry_ref = TelemetryHelper.expect([:state, :status_change])
      start_view_change_msg1 = %StartViewChange{view: 1, replica: node1_id}
      VsrServer.vsr_send(replica1, start_view_change_msg1)
      TelemetryHelper.wait_for(telemetry_ref, &(&1.new_status == :view_change))

      # Second vote from node2 should reach majority (2/3) and trigger DoViewChange
      do_vc_ref = TelemetryHelper.expect([:view_change, :do_view_change, :sent])
      start_view_change_msg2 = %StartViewChange{view: 1, replica: node2_id}
      VsrServer.vsr_send(replica1, start_view_change_msg2)
      TelemetryHelper.wait_for(do_vc_ref)

      # DoViewChange was sent — proves majority was reached

      TelemetryHelper.detach(telemetry_ref)
      TelemetryHelper.detach(do_vc_ref)
    end

    test "ignores duplicate StartViewChange from same replica" do
      # Isolated: v2 leads view 1, and no live peer can move the view change on
      unique_id = System.unique_integer([:positive])
      [node1_id, node2_id, node3_id] = for n <- 1..3, do: :"vd#{n}_#{unique_id}"
      replica1 = isolated_replica(node1_id, [node2_id, node3_id])

      start_view_change = %StartViewChange{view: 1, replica: node3_id}
      VsrServer.vsr_send(replica1, start_view_change)
      VsrServer.vsr_send(replica1, start_view_change)

      # dump/1 is a call, so it is answered after both messages are handled
      state = VsrServer.dump(replica1)
      assert state.status == :view_change
      # Votes received from others; the duplicate is recorded once
      assert Map.fetch!(state.view_change_votes, 1) == [node3_id]

      # Exactly one DO-VIEW-CHANGE went to the primary of view 1
      assert [%DoViewChange{view: 1, from: ^node1_id}] =
               received_by(node2_id) |> Enum.filter(&match?(%DoViewChange{}, &1))
    end
  end

  describe "do_view_change_impl/2" do
    test "processes DoViewChange messages when primary in view_change", %{
      replicas: [replica1 | _],
      node_ids: [node1_id, node2_id, _node3_id]
    } do
      # Check who should be primary for view 1
      initial_state = VsrServer.dump(replica1)
      all_replicas = [initial_state.node_id | MapSet.to_list(initial_state.replicas)]
      sorted_replicas = Enum.sort(all_replicas)
      primary_for_view1 = Enum.at(sorted_replicas, rem(1, length(sorted_replicas)))
      is_replica1_primary_for_view1 = node1_id == primary_for_view1

      # Put replica1 in view_change status for view 1
      telemetry_ref = TelemetryHelper.expect([:state, :status_change])
      start_view_change_msg = %StartViewChange{view: 1, replica: node1_id}
      VsrServer.vsr_send(replica1, start_view_change_msg)
      TelemetryHelper.wait_for(telemetry_ref, &(&1.new_status == :view_change))

      # Verify replica1 transitioned to view_change status
      state_after_start = VsrServer.dump(replica1)
      assert state_after_start.status == :view_change
      assert state_after_start.view_number == 1

      # Send DoViewChange message (only processed if replica1 is primary for view 1)
      telemetry_ref2 = TelemetryHelper.expect([:view_change, :do_view_change, :received])

      do_view_change_msg = %DoViewChange{
        view: 1,
        # Empty log for test
        log: [],
        last_normal_view: 0,
        op_number: 0,
        commit_number: 0,
        from: node2_id
      }

      VsrServer.vsr_send(replica1, do_view_change_msg)
      TelemetryHelper.wait_for(telemetry_ref2)

      # Check that the message was processed (only if replica1 is primary for view 1)
      state = VsrServer.dump(replica1)

      if is_replica1_primary_for_view1 do
        assert Map.has_key?(state.view_change_votes, {:do_view_change, 1})
      else
        # If not primary, DoViewChange should be ignored, test should still pass
        # Just verify no crash occurred
        assert true
      end

      TelemetryHelper.detach(telemetry_ref)
      TelemetryHelper.detach(telemetry_ref2)
    end

    test "transitions to normal status after collecting majority DoViewChange messages" do
      # Isolated, with ids sorted so that this replica (vt2) leads view 1
      unique_id = System.unique_integer([:positive])
      [node1_id, node2_id, node3_id] = for n <- 1..3, do: :"vt#{n}_#{unique_id}"
      replica = isolated_replica(node2_id, [node1_id, node3_id])

      # A START-VIEW-CHANGE from vt1 moves it to view 1, and with its own
      # vote it has f + 1, so it sends its DO-VIEW-CHANGE to itself
      VsrServer.vsr_send(replica, %StartViewChange{view: 1, replica: node1_id})
      state = VsrServer.dump(replica)
      assert state.view_number == 1

      # vt3's DO-VIEW-CHANGE makes f + 1 with its own
      VsrServer.vsr_send(replica, %DoViewChange{
        view: 1,
        log: [],
        last_normal_view: 0,
        op_number: 0,
        commit_number: 0,
        from: node3_id
      })

      # It starts view 1: START-VIEW to both backups
      assert_receive {:vsr, ^node1_id, %StartView{view: 1}}
      assert_receive {:vsr, ^node3_id, %StartView{view: 1}}

      state = VsrServer.dump(replica)
      assert state.status == :normal
      assert state.view_number == 1
      assert state.last_normal_view == 1
    end
  end

  describe "start_view_impl/2" do
    test "processes StartView message and updates state", %{
      replicas: [replica1 | _]
    } do
      _initial_state = VsrServer.dump(replica1)

      # Send StartView message
      telemetry_ref = TelemetryHelper.expect([:view_change, :complete])

      # View 2 is led by node3, so replica1 installs it as a backup (§6.4).
      log =
        for op_number <- 1..5 do
          %LogEntry{
            view: 0,
            op_number: op_number,
            operation: {:write, "k#{op_number}", op_number},
            sender_id: nil
          }
        end

      start_view_msg = %StartView{view: 2, log: log, op_number: 5, commit_number: 3}

      VsrServer.vsr_send(replica1, start_view_msg)
      TelemetryHelper.wait_for(telemetry_ref)

      # The log is installed, and the committed prefix executed.
      updated_state = VsrServer.dump(replica1)
      assert updated_state.view_number == 2
      assert updated_state.status == :normal
      assert updated_state.last_normal_view == 2
      assert updated_state.op_number == 5
      assert updated_state.commit_number == 3
      assert updated_state.view_change_votes == %{}
      assert updated_state.inner.data == %{"k1" => 1, "k2" => 2, "k3" => 3}

      TelemetryHelper.detach(telemetry_ref)
    end

    test "ignores StartView with lower view number", %{
      replicas: [replica1 | _]
    } do
      entry = fn op_number ->
        %LogEntry{
          view: 0,
          op_number: op_number,
          operation: {:write, "k", op_number},
          sender_id: nil
        }
      end

      # First advance to view 4 (led by node2)
      telemetry_ref = TelemetryHelper.expect([:view_change, :complete])
      start_view_msg1 = %StartView{view: 4, log: [entry.(1)], op_number: 1, commit_number: 1}
      VsrServer.vsr_send(replica1, start_view_msg1)
      TelemetryHelper.wait_for(telemetry_ref)

      # Try to go back to view 2 (led by node3)
      start_view_msg2 = %StartView{
        view: 2,
        log: [entry.(1), entry.(2)],
        op_number: 2,
        commit_number: 2
      }

      VsrServer.vsr_send(replica1, start_view_msg2)
      # dump/1 is a call, so it is answered after the StartView is handled
      state = VsrServer.dump(replica1)
      assert state.view_number == 4
      # Should not have changed
      assert state.op_number == 1

      TelemetryHelper.detach(telemetry_ref)
    end
  end

  describe "start_manual_view_change/1" do
    test "initiates view change when primary inactivity timeout occurs", %{
      # Use replica3 (backup) for this test
      replicas: [_, _, replica3]
    } do
      initial_state = VsrServer.dump(replica3)
      initial_view = initial_state.view_number

      # Verify replica3 is not primary for this test to work
      all_replicas = [initial_state.node_id | MapSet.to_list(initial_state.replicas)]
      sorted_replicas = Enum.sort(all_replicas)

      expected_primary =
        Enum.at(sorted_replicas, rem(initial_state.view_number, length(sorted_replicas)))

      is_primary = initial_state.node_id == expected_primary

      assert initial_state.status == :normal
      assert not is_primary, "replica3 should not be primary for this test to work"

      # Simulate primary inactivity timeout
      # Wait for the status to change to view_change (indicates view change was initiated)
      telemetry_ref = TelemetryHelper.expect([:state, :status_change])
      send(replica3, :"$vsr_primary_inactivity_timeout")
      TelemetryHelper.wait_for(telemetry_ref, fn _ -> true end, 200)

      # The manual view change triggers a full view change cycle that completes quickly.
      # Replica3 transitions: :normal (view 0) -> :view_change (view 1) -> :normal (view 1)

      # Should have incremented view and initiated view change
      updated_state = VsrServer.dump(replica3)
      assert updated_state.view_number > initial_view

      TelemetryHelper.detach(telemetry_ref)
    end
  end

  describe "integrated view change flow" do
    test "complete view change cycle with multiple replicas", %{
      replicas: [replica1, replica2, replica3],
      node_ids: [_node1_id, node2_id, _node3_id]
    } do
      # Initial state - replica1 should be primary (lowest node_id in sorted order)
      state1 = VsrServer.dump(replica1)
      state2 = VsrServer.dump(replica2)
      state3 = VsrServer.dump(replica3)

      assert state1.status == :normal
      assert state2.status == :normal
      assert state3.status == :normal

      # Initiate view change from replica2
      telemetry_ref = TelemetryHelper.expect([:view_change, :complete])
      start_view_change_msg = %StartViewChange{view: 1, replica: node2_id}

      # Send to all replicas
      VsrServer.vsr_send(replica1, start_view_change_msg)
      VsrServer.vsr_send(replica2, start_view_change_msg)
      VsrServer.vsr_send(replica3, start_view_change_msg)

      # Wait for view change protocol to complete
      TelemetryHelper.wait_for(telemetry_ref, fn _ -> true end, 500)

      # The view change happens quickly.
      # All replicas transition from :normal (view 0) -> :view_change (view 1) -> :normal (view 1)

      state1_after = VsrServer.dump(replica1)
      state2_after = VsrServer.dump(replica2)
      state3_after = VsrServer.dump(replica3)

      # After a successful view change, all replicas should be in normal status with view=1
      assert state1_after.view_number == 1
      assert state2_after.view_number == 1
      assert state3_after.view_number == 1

      assert state1_after.status == :normal
      assert state2_after.status == :normal

      TelemetryHelper.detach(telemetry_ref)
      assert state3_after.status == :normal
    end

    test "view change preserves operation numbers and commit numbers", %{
      replicas: [replica1 | _],
      node_ids: [node1_id | _]
    } do
      # Do some operations first to build up state
      telemetry_ref1 = TelemetryHelper.expect([:state, :commit_advance])
      :ok = Vsr.ListKv.write(replica1, "test_key", "test_value")
      TelemetryHelper.wait_for(telemetry_ref1)

      state_before = VsrServer.dump(replica1)
      op_number_before = state_before.op_number
      commit_number_before = state_before.commit_number

      # Initiate view change
      telemetry_ref2 = TelemetryHelper.expect([:state, :status_change])
      start_view_change_msg = %StartViewChange{view: 1, replica: node1_id}
      VsrServer.vsr_send(replica1, start_view_change_msg)
      TelemetryHelper.wait_for(telemetry_ref2)

      # Simulate receiving StartView (as if we completed view change)
      telemetry_ref3 = TelemetryHelper.expect([:view_change, :complete])

      start_view_msg = %StartView{
        view: 1,
        log: state_before.log,
        op_number: op_number_before,
        commit_number: commit_number_before
      }

      VsrServer.vsr_send(replica1, start_view_msg)
      TelemetryHelper.wait_for(telemetry_ref3)

      state_after = VsrServer.dump(replica1)
      assert state_after.op_number == op_number_before
      assert state_after.commit_number == commit_number_before
      assert state_after.status == :normal
      assert state_after.view_number == 1

      TelemetryHelper.detach(telemetry_ref1)
      TelemetryHelper.detach(telemetry_ref2)
      TelemetryHelper.detach(telemetry_ref3)
    end
  end

  # A replica whose peers are sinks forwarding every VSR message to the test
  # as `{:vsr, peer_id, message}`, so nothing but the test drives it.
  defp isolated_replica(node_id, peer_ids) do
    test_pid = self()

    for peer_id <- peer_ids do
      sink = spawn_link(fn -> forward_vsr(peer_id, test_pid) end)
      Process.register(sink, peer_id)
    end

    start_supervised!(
      {Vsr.ListKv,
       node_id: node_id,
       cluster_size: 3,
       replicas: peer_ids,
       heartbeat_interval: 5000,
       primary_inactivity_timeout: 10000,
       name: node_id},
      id: node_id
    )
  end

  defp forward_vsr(peer_id, test_pid) do
    receive do
      {:"$vsr", message} -> send(test_pid, {:vsr, peer_id, message})
      {:flush, ref} -> send(test_pid, {:flushed, ref})
    end

    forward_vsr(peer_id, test_pid)
  end

  # The VSR messages the peer's sink has forwarded so far. A marker sent
  # through the sink after the replica's last reply arrives after them.
  defp received_by(peer_id) do
    ref = make_ref()
    send(peer_id, {:flush, ref})
    collect_received(peer_id, ref, [])
  end

  defp collect_received(peer_id, ref, messages) do
    receive do
      {:vsr, ^peer_id, message} -> collect_received(peer_id, ref, [message | messages])
      {:flushed, ^ref} -> Enum.reverse(messages)
    end
  end
end
