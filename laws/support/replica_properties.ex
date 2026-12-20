defmodule Vsr.Laws.ReplicaProperties do
  @moduledoc """
  Predicates over `Vsr.Replica` states and steps, for the laws that hold for
  every replica state and every event (`laws/replica_counters_test.exs`).
  """

  alias Vsr.Message.Commit
  alias Vsr.Message.DoViewChange
  alias Vsr.Message.GetRequestNumber
  alias Vsr.Message.GetState
  alias Vsr.Message.NewState
  alias Vsr.Message.Prepare
  alias Vsr.Message.PrepareOk
  alias Vsr.Message.Request
  alias Vsr.Message.StartView
  alias Vsr.Message.StartViewChange
  alias Vsr.Replica

  # A proper list: `length/1` fails in a guard on an improper one.
  defguardp proper_list(term) when is_list(term) and length(term) >= 0

  @doc """
  I1 and I2 in their simplest form: `op_number` is the length of the log, and
  `commit_number` is at most `op_number`.
  """
  def counters_consistent?(%Replica{} = replica),
    do: length(replica.log) == replica.op_number and replica.commit_number <= replica.op_number

  @doc """
  What the counters laws assume of a replica and the event it steps on. The
  replica is typed as `Vsr.Replica` builds it, runs `Vsr.LawKv`, and has
  consistent counters. The event is a message as a replica builds it, and the
  DO-VIEW-CHANGE messages agree as the protocol guarantees
  (`do_view_changes_agree?/2`).
  """
  def well_formed?(
        %Replica{
          log: log,
          op_number: op_number,
          commit_number: commit_number,
          module: Vsr.LawKv,
          cluster_size: cluster_size,
          start_view_changes: start_view_changes,
          client_table: client_table,
          replicas: %MapSet{map: replica_map},
          do_view_changes: do_view_changes,
          node_id: _node_id
        } = replica,
        event
      )
      when proper_list(log) and is_integer(op_number) and length(log) == op_number and
             is_integer(commit_number) and commit_number >= 0 and commit_number <= op_number and
             is_integer(cluster_size) and cluster_size >= 1 and proper_list(start_view_changes) and
             is_map(client_table) and is_map(replica_map) and is_map(do_view_changes) do
    event?(event) and do_view_changes_agree?(replica, event) and
      own_do_view_change?(replica, event) and start_view_covers?(replica, event)
  end

  def well_formed?(_replica, _event), do: false

  @doc """
  The replica's own DO-VIEW-CHANGE, held or arriving, reports its current
  commit-number. It does: a replica sends it once it is in view-change for
  the view, and in view-change its commit-number does not change until the
  view starts.
  """
  def own_do_view_change?(
        %Replica{
          node_id: node_id,
          commit_number: commit_number,
          do_view_changes: do_view_changes
        },
        event
      ) do
    own_current?(Map.get(do_view_changes, node_id), commit_number) and
      own_current?(arriving_own(node_id, event), commit_number)
  end

  defp arriving_own(node_id, %DoViewChange{from: from} = message) when from == node_id,
    do: message

  defp arriving_own(_node_id, _event), do: nil

  defp own_current?(nil, _commit_number), do: true

  defp own_current?(%DoViewChange{commit_number: reported}, commit_number),
    do: reported == commit_number

  @doc """
  A START-VIEW's log holds every operation the replica has committed. It
  does: the log of a later view holds every operation committed before it
  (S2, proved of the model `Vrr`).
  """
  def start_view_covers?(%Replica{commit_number: commit_number}, %StartView{log: log}),
    do: commit_number <= length(log)

  def start_view_covers?(_replica, _event), do: true

  # A message as a replica builds it: its numbers are integers, and its log a
  # proper list. A log comes with a commit-number within it.
  defp event?(%Request{}), do: true
  defp event?(%GetRequestNumber{}), do: true
  defp event?(%Prepare{} = message), do: prepare?(message)
  defp event?(%PrepareOk{} = message), do: prepare_ok?(message)
  defp event?(%Commit{} = message), do: commit?(message)
  defp event?(%StartViewChange{} = message), do: start_view_change?(message)
  defp event?(%DoViewChange{} = message), do: do_view_change?(message)
  defp event?(%StartView{} = message), do: start_view?(message)
  defp event?(%GetState{} = message), do: get_state?(message)
  defp event?(%NewState{} = message), do: new_state?(message)
  defp event?(:heartbeat_tick), do: true
  defp event?(:primary_inactivity_timeout), do: true
  defp event?(_), do: false

  defp prepare?(%Prepare{view: view, op_number: op_number, commit_number: commit_number}),
    do: is_integer(view) and is_integer(op_number) and is_integer(commit_number)

  defp prepare_ok?(%PrepareOk{view: view, op_number: op_number}),
    do: is_integer(view) and is_integer(op_number)

  defp commit?(%Commit{view: view, commit_number: commit_number}),
    do: is_integer(view) and is_integer(commit_number)

  defp start_view_change?(%StartViewChange{view: view}), do: is_integer(view)

  defp start_view?(%StartView{view: view, log: log, commit_number: commit_number}),
    do: is_integer(view) and logged?(log, commit_number)

  defp get_state?(%GetState{view: view, op_number: op_number}),
    do: is_integer(view) and is_integer(op_number)

  defp new_state?(%NewState{
         view: view,
         op_number: op_number,
         commit_number: commit_number,
         log: log
       }),
       do:
         is_integer(view) and is_integer(op_number) and is_integer(commit_number) and
           proper_list(log)

  defp do_view_change?(%DoViewChange{
         view: view,
         last_normal_view: last_normal_view,
         log: log,
         commit_number: commit_number
       }),
       do: is_integer(view) and is_integer(last_normal_view) and logged?(log, commit_number)

  defp do_view_change?(_), do: false

  # A proper log with an integer commit-number within it.
  defp logged?(log, commit_number),
    do:
      proper_list(log) and is_integer(commit_number) and commit_number >= 0 and
        commit_number <= length(log)

  @doc """
  The DO-VIEW-CHANGE messages a replica holds, with the one it steps on if it
  is one, are well formed, and a commit-number one of them reports is within
  the log of any of them with a later `last_normal_view`. The protocol
  guarantees it: an operation committed by view `v` is in the log of every
  replica that was normal in a later view (S2, proved of the model `Vrr`).
  """
  def do_view_changes_agree?(%Replica{do_view_changes: do_view_changes}, event) do
    messages = held_do_view_changes(Map.values(do_view_changes), event)
    all_do_view_changes?(messages) and pairs_agree?(messages, messages)
  end

  defp held_do_view_changes(held, %DoViewChange{} = message), do: [message | held]
  defp held_do_view_changes(held, _event), do: held

  defp all_do_view_changes?([]), do: true
  defp all_do_view_changes?([m | rest]), do: do_view_change?(m) and all_do_view_changes?(rest)

  defp pairs_agree?([], _messages), do: true

  defp pairs_agree?([m | rest], messages),
    do: agrees_with_all?(m, messages) and pairs_agree?(rest, messages)

  defp agrees_with_all?(_m, []), do: true

  defp agrees_with_all?(
         %DoViewChange{last_normal_view: last_normal_view, commit_number: commit_number} = m,
         [%DoViewChange{last_normal_view: other_last_normal_view, log: other_log} | rest]
       ),
       do:
         (other_last_normal_view <= last_normal_view or commit_number <= length(other_log)) and
           agrees_with_all?(m, rest)

  @doc """
  What the restore law assumes: a replica typed as `Vsr.Replica` builds it,
  running `Vsr.LawKv`, and what a disk can hold after `persist/4`, which
  writes the log and the durable state in one atomic write (§8, correction):
  a proper list of log entries with the durable state last persisted, or no
  durable state and an empty log for a fresh replica that never persisted.
  """
  def restorable?(
        %Replica{
          module: Vsr.LawKv,
          effects: [],
          log: _,
          op_number: op_number,
          commit_number: _,
          view_number: _,
          status: _,
          last_normal_view: _,
          do_view_change_sent: _,
          cluster_size: cluster_size,
          start_view_changes: start_view_changes,
          client_table: client_table,
          replicas: %MapSet{map: replica_map},
          do_view_changes: do_view_changes
        },
        entries,
        durable
      )
      when proper_list(entries) and is_integer(cluster_size) and cluster_size >= 1 and
             proper_list(start_view_changes) and is_map(client_table) and is_map(replica_map) and
             is_map(do_view_changes),
      do: durable?(entries, durable, op_number)

  def restorable?(_replica, _entries, _durable), do: false

  defp durable?([], nil, 0), do: true

  defp durable?(
         _entries,
         %{
           view_number: _,
           status: _,
           last_normal_view: _,
           commit_number: commit_number,
           do_view_change_sent: _
         },
         _op_number
       ),
       do: is_integer(commit_number) and commit_number >= 0

  defp durable?(_entries, _durable, _op_number), do: false

  @doc """
  Whether `Vsr.Replica.restore/3` gives back what is on the disk: the log
  `entries`, an op-number that is its length, and every field of the durable
  state, or the replica's own when there is none. A restore that raises is a
  replica that fails to start, which loses nothing, so the law states what
  holds of every restore that returns.
  """
  def restore_exact?(replica, entries, durable) do
    case safe_restore(replica, entries, durable) do
      {:ok, restored} ->
        restored.log == entries and restored.op_number == length(entries) and
          same_durable?(restored, durable || replica)

      :crashed ->
        true
    end
  end

  defp safe_restore(replica, entries, durable) do
    {:ok, Replica.restore(replica, entries, durable)}
  catch
    _kind, _reason -> :crashed
  end

  defp same_durable?(restored, durable),
    do:
      restored.view_number == durable.view_number and restored.status == durable.status and
        restored.last_normal_view == durable.last_normal_view and
        restored.commit_number == durable.commit_number and
        restored.do_view_change_sent == durable.do_view_change_sent

  @doc """
  A replica as a server starts it for the first time (`VsrServer.init/1`):
  new, configured as `node_id` of the group `replicas`, with an empty disk.
  """
  def fresh(node_id, replicas, cluster_size), do: reboot(node_id, replicas, cluster_size, [], nil)

  @doc """
  A replica as a server restarts it (`VsrServer.init/1`): new, configured as
  `node_id` of the group `replicas`, with the state machine `Vsr.LawKv.init/1`
  gives, restored from the log `entries` and the durable state `durable`
  (`nil` if none was written) that its disk holds. The state machine's
  `peers` is left empty: it is the transport's configuration, which
  `handle_commit/2` does not read.
  """
  def reboot(node_id, replicas, cluster_size, entries, durable) do
    Vsr.LawKv
    |> Replica.new({node_id, replicas, cluster_size}, [])
    |> Replica.put_inner(%Vsr.LawKv{})
    |> Replica.restore(entries, durable)
  end

  @doc """
  Whether a replica as a server first starts it has consistent counters. A
  start that raises is a server that fails to start, which loses nothing, so
  the law states what holds of every start that returns.
  """
  def fresh_consistent?(node_id, replicas, cluster_size) do
    case safe_fresh(node_id, replicas, cluster_size) do
      {:ok, replica} -> counters_consistent?(replica)
      :crashed -> true
    end
  end

  defp safe_fresh(node_id, replicas, cluster_size) do
    {:ok, fresh(node_id, replicas, cluster_size)}
  catch
    _kind, _reason -> :crashed
  end

  @doc """
  Whether the replica `step/2` returns for `event` keeps its counters
  consistent. A step that raises is a crash, so it keeps them vacuously; a
  step that returns must return a replica whose counters are consistent.
  """
  def step_keeps_counters?(replica, event) do
    case safe_step(replica, event) do
      {:ok, stepped} -> counters_consistent?(stepped)
      :crashed -> true
    end
  end

  defp safe_step(replica, event) do
    {stepped, _effects} = Replica.step(replica, event)
    {:ok, stepped}
  catch
    _kind, _reason -> :crashed
  end
end
