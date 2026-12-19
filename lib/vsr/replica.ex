defmodule Vsr.Replica do
  @moduledoc """
  The replica protocol of Viewstamped Replication Revisited, as a pure state
  machine (SPECIFICATION.md §3–§8).

  `step/2` takes a replica and one event and returns the new replica and the
  effects the event calls for. The events are:

    * a VSR message from another replica, or a client's REQUEST or
      GET-REQUEST-NUMBER
    * `:heartbeat_tick` — the primary's idle timer expired (§5.6)
    * `:primary_inactivity_timeout` — a backup heard nothing from the primary,
      or a view change stalled (§6.1, §6.6)

  The effects, which must be carried out in the order given:

    * `{:persist, durable_state, log_write}` — write the durable state, and
      the change to the log since the last write (`nil` for none), to stable
      storage in one atomic write (§8). It precedes every message whose
      content depends on it, and closes every step that changed either.
    * `{:send, node_id, message}` — send a VSR message to another replica
    * `{:reply, client_id, message}` — send a `Vsr.Message.Reply` or a
      `Vsr.Message.RequestNumber` to a client
    * `:restart_heartbeat_timer`, `:stop_heartbeat_timer`,
      `:restart_primary_inactivity_timer`, `:stop_primary_inactivity_timer` —
      cancel the timer, and for a restart schedule it again

  A replica does no I/O: `VsrServer` carries out the effects. The one
  function of the application it calls is the state machine's
  `handle_commit/2`, which must be a function of the operation and the state
  alone. Telemetry events are emitted as the replica steps; they observe it
  and change nothing, and the formal-verification build compiles them out.

  The log is kept here as the list of entries numbered `1..op_number`. The
  application's log callbacks are the stable storage behind it.
  """

  require Vsr.Telemetry

  alias Vsr.Configuration
  alias Vsr.LogEntry
  alias Vsr.Message.Commit
  alias Vsr.Message.DoViewChange
  alias Vsr.Message.GetRequestNumber
  alias Vsr.Message.GetState
  alias Vsr.Message.NewState
  alias Vsr.Message.Prepare
  alias Vsr.Message.PrepareOk
  alias Vsr.Message.Reply
  alias Vsr.Message.Request
  alias Vsr.Message.RequestNumber
  alias Vsr.Message.StartView
  alias Vsr.Message.StartViewChange
  alias Vsr.Telemetry

  # Section 0: Types and Constants

  @type node_id :: term()

  # For each client, its latest request number and, once that request has
  # executed, its result (§3).
  @type client_entry :: {non_neg_integer(), :pending | {:executed, result :: term()}}

  @type event ::
          Request.t()
          | GetRequestNumber.t()
          | Prepare.t()
          | PrepareOk.t()
          | Commit.t()
          | StartViewChange.t()
          | DoViewChange.t()
          | StartView.t()
          | GetState.t()
          | NewState.t()
          | :heartbeat_tick
          | :primary_inactivity_timeout

  @type effect ::
          {:persist, VsrServer.durable_state(), VsrServer.log_write()}
          | {:send, node_id(), struct()}
          | {:reply, client_id :: term(), Reply.t() | RequestNumber.t()}
          | :restart_heartbeat_timer
          | :stop_heartbeat_timer
          | :restart_primary_inactivity_timer
          | :stop_primary_inactivity_timer

  @type t :: %__MODULE__{
          module: module(),
          inner: term(),
          node_id: node_id(),
          replicas: MapSet.t(node_id()),
          cluster_size: non_neg_integer() | nil,
          status: :uninitialized | :normal | :view_change,
          view_number: non_neg_integer(),
          op_number: non_neg_integer(),
          commit_number: non_neg_integer(),
          last_normal_view: non_neg_integer(),
          log: [LogEntry.t()],
          client_table: %{optional(term()) => client_entry()},
          prepare_oks: %{optional(node_id()) => non_neg_integer()},
          start_view_changes: [node_id()],
          do_view_changes: %{optional(node_id()) => DoViewChange.t()},
          do_view_change_sent: boolean(),
          log_write: VsrServer.log_write(),
          effects: [effect()]
        }

  @enforce_keys [:module]
  defstruct @enforce_keys ++
              [
                :inner,
                :node_id,
                :cluster_size,
                replicas: MapSet.new(),
                status: :uninitialized,
                view_number: 0,
                op_number: 0,
                commit_number: 0,
                last_normal_view: 0,
                log: [],
                client_table: %{},
                prepare_oks: %{},
                start_view_changes: [],
                do_view_changes: %{},
                do_view_change_sent: false,
                log_write: nil,
                effects: []
              ]

  @settable_fields [:view_number, :op_number, :commit_number, :last_normal_view, :status]

  # Section 1: Public API

  @doc """
  A replica of the state machine `module`, configured with `cluster` —
  `{node_id, replicas, cluster_size}`, or `nil` to configure it later with
  `configure/4` — and starting from `fields`, which may set any of
  #{inspect(@settable_fields)}.
  """
  @spec new(module(), {node_id(), Enumerable.t(), non_neg_integer() | nil} | nil, keyword()) ::
          t()
  def new(module, cluster, fields) do
    %__MODULE__{module: module}
    |> configure_cluster(cluster)
    |> struct!(Keyword.take(fields, @settable_fields))
  end

  @doc "The fields `new/3` accepts."
  @spec settable_fields() :: [atom()]
  def settable_fields, do: @settable_fields

  @doc """
  Sets the replica's node id and the other replicas of its group, and makes
  it normal. `cluster_size` defaults to the number of replicas, this one
  included.
  """
  @spec configure(t(), node_id(), Enumerable.t(), non_neg_integer() | nil) :: t()
  def configure(replica, node_id, replicas, cluster_size) do
    others = replicas |> MapSet.new() |> MapSet.delete(node_id)

    %{
      replica
      | node_id: node_id,
        replicas: others,
        cluster_size: cluster_size || MapSet.size(others) + 1,
        status: :normal
    }
  end

  @doc """
  Starts the replica from what is on its disk: the log `entries` and the
  durable state last persisted, or `nil` for a replica that has never
  persisted any (§8, correction). A restarted replica takes its op-number
  from the log, and rebuilds the state machine and the client table, which
  are caches of the log, by executing the committed prefix again without
  replying.
  """
  @spec restore(t(), [LogEntry.t()], VsrServer.durable_state() | nil) :: t()
  def restore(replica, entries, nil), do: %{replica | log: entries}

  def restore(replica, entries, durable) do
    %{
      replica
      | view_number: durable.view_number,
        status: durable.status,
        last_normal_view: durable.last_normal_view,
        do_view_change_sent: durable.do_view_change_sent,
        log: entries,
        op_number: length(entries),
        commit_number: 0
    }
    |> apply_committed_operations(durable.commit_number, false)
    |> rebuild_client_table()
  end

  @doc """
  Handles one event, and returns the new replica and the effects it calls
  for, in order.
  """
  @spec step(t(), event()) :: {t(), [effect()]}
  def step(%__MODULE__{effects: [], log_write: nil} = replica, event) do
    durable = durable_state(replica)
    stepped = route(event, replica)

    # §8 (correction): a change to the durable state or the log reaches the
    # disk even when the step sends nothing, so that a restart loses nothing.
    stepped =
      if durable_state(stepped) == durable and stepped.log_write == nil,
        do: stepped,
        else: emit_persist(stepped)

    {%{stepped | effects: []}, Enum.reverse(stepped.effects)}
  end

  @doc "The state that must be durable before the replica sends anything (§8)."
  @spec durable_state(t()) :: VsrServer.durable_state()
  def durable_state(replica) do
    %{
      view_number: replica.view_number,
      status: replica.status,
      last_normal_view: replica.last_normal_view,
      commit_number: replica.commit_number,
      do_view_change_sent: replica.do_view_change_sent
    }
  end

  @doc "Replaces the state machine's state, which the application's callbacks change."
  @spec put_inner(t(), term()) :: t()
  def put_inner(replica, inner), do: %{replica | inner: inner}

  @doc "Whether the replica is the primary of its view (§4)."
  @spec primary?(t()) :: boolean()
  def primary?(replica), do: replica.node_id == primary(replica)

  @doc """
  Whether the replica is the primary of its view, in status normal: the
  replica that processes requests and sends heartbeats, and the only one
  that does not time out on the primary (§5.6, §6.1).
  """
  @spec normal_primary?(t()) :: boolean()
  def normal_primary?(replica), do: replica.status == :normal and primary?(replica)

  # Section 2: Event router

  defp route(event, replica) do
    case event do
      %Request{} -> request_impl(event, replica)
      %GetRequestNumber{} -> get_request_number_impl(event, replica)
      %Prepare{} -> prepare_impl(event, replica)
      %PrepareOk{} -> prepare_ok_impl(event, replica)
      %Commit{} -> commit_impl(event, replica)
      %StartViewChange{} -> start_view_change_impl(event, replica)
      %DoViewChange{} -> do_view_change_impl(event, replica)
      %StartView{} -> start_view_impl(event, replica)
      %GetState{} -> get_state_impl(event, replica)
      %NewState{} -> new_state_impl(event, replica)
      :heartbeat_tick -> heartbeat_tick_impl(replica)
      :primary_inactivity_timeout -> primary_inactivity_timeout_impl(replica)
    end
  end

  # Section 3: Normal operation (§5)

  # §5.2: only a normal primary processes requests; backups ignore them, and
  # the client re-sends to every replica if it gets no reply.
  defp request_impl(%Request{} = request, replica) do
    if normal_primary?(replica),
      do: primary_request(Map.fetch(replica.client_table, request.client_id), request, replica),
      else: replica
  end

  # An older request: drop it.
  defp primary_request({:ok, {recorded, _}}, request, replica)
       when request.request_number < recorded,
       do: replica

  # The recorded request, already executed: re-send its REPLY.
  defp primary_request({:ok, {recorded, {:executed, result}}}, request, replica)
       when request.request_number == recorded,
       do: emit_reply(replica, request.client_id, request.request_number, result)

  # The recorded request, not yet executed: drop it.
  defp primary_request({:ok, {recorded, :pending}}, request, replica)
       when request.request_number == recorded,
       do: replica

  # A new request: the client's first, or later than the one recorded.
  defp primary_request({:ok, {_recorded, _}}, request, replica),
    do: process_new_request(request, replica)

  defp primary_request(:error, request, replica), do: process_new_request(request, replica)

  # §8.1: a restarted client fetches its latest request number. Any replica
  # answers from its client table, in any status: the client takes the
  # largest answer of f + 1 replicas.
  defp get_request_number_impl(%GetRequestNumber{client_id: client_id}, replica) do
    request_number =
      case Map.fetch(replica.client_table, client_id) do
        {:ok, {recorded, _}} -> recorded
        :error -> 0
      end

    emit(
      replica,
      {:reply, client_id,
       %RequestNumber{replica: replica.node_id, request_number: request_number}}
    )
  end

  # §5.2 step 2: the primary appends the request and sends PREPARE.
  defp process_new_request(%Request{} = request, replica) do
    Telemetry.execute(
      [:protocol, :client_request, :start],
      replica,
      %{count: 1},
      %{
        operation: inspect(request.operation),
        client_id: request.client_id,
        request_number: request.request_number
      }
    )

    appended =
      append_log_entry(replica, %LogEntry{
        view: replica.view_number,
        op_number: replica.op_number + 1,
        operation: request.operation,
        client_id: request.client_id,
        request_number: request.request_number
      })

    Telemetry.execute(
      [:protocol, :prepare, :sent],
      appended,
      %{count: MapSet.size(appended.replicas)},
      %{}
    )

    appended
    |> broadcast(%Prepare{
      view: appended.view_number,
      op_number: appended.op_number,
      operation: request.operation,
      client_id: request.client_id,
      request_number: request.request_number,
      commit_number: appended.commit_number
    })
    # With f = 0 (a group of one) the operation is committed at once (§5.4).
    |> commit_prepared()
  end

  # §5.1: PREPARE, PREPARE-OK and COMMIT are processed only in status normal
  # and for the receiver's own view. A message of a later view means the
  # receiver is behind (§7, case 2).
  defp normal_message_view(view, replica) do
    cond do
      replica.status != :normal -> :drop
      view < replica.view_number -> :drop
      view > replica.view_number -> :later
      view == replica.view_number -> :current
    end
  end

  # §5.3
  defp prepare_impl(%Prepare{} = prepare, replica) do
    Telemetry.execute(
      [:protocol, :prepare, :received],
      replica,
      %{count: 1},
      %{prepare_view: prepare.view, prepare_op_number: prepare.op_number}
    )

    case normal_message_view(prepare.view, replica) do
      :drop ->
        replica

      :later ->
        start_state_transfer(replica, prepare.view, primary_for_view(prepare.view, replica))

      :current ->
        replica
        |> reset_primary_inactivity_timer()
        |> accept_prepare(prepare)
    end
  end

  defp accept_prepare(replica, prepare) do
    cond do
      # Only backups accept PREPAREs.
      primary?(replica) ->
        replica

      # A duplicate: the backup has this entry from this view already (step 2).
      prepare.op_number <= replica.op_number ->
        replica

      # A gap: the backup never adds an entry out of order, and asks for the
      # requests it is missing (step 1, §7 case 1).
      prepare.op_number > replica.op_number + 1 ->
        request_missing_operations(replica)

      # Step 3, then step 4: the commit-number applies as in COMMIT (§5.5).
      prepare.op_number == replica.op_number + 1 ->
        replica
        |> append_log_entry(%LogEntry{
          view: prepare.view,
          op_number: prepare.op_number,
          operation: prepare.operation,
          client_id: prepare.client_id,
          request_number: prepare.request_number
        })
        |> apply_commit_number(prepare.commit_number)
        |> send_prepare_ok()
    end
  end

  # §5.4
  defp prepare_ok_impl(%PrepareOk{} = prepare_ok, replica) do
    Telemetry.execute(
      [:protocol, :prepare_ok, :received],
      replica,
      %{count: 1},
      %{prepare_ok_op_number: prepare_ok.op_number, from: prepare_ok.replica}
    )

    case normal_message_view(prepare_ok.view, replica) do
      :drop ->
        replica

      # The sender is in the later view, so it can answer GET-STATE.
      :later ->
        start_state_transfer(replica, prepare_ok.view, prepare_ok.replica)

      :current ->
        if primary?(replica) and prepare_ok.replica != replica.node_id,
          do: replica |> record_prepare_ok(prepare_ok) |> commit_prepared(),
          else: replica
    end
  end

  # A PREPARE-OK for op n says the sender has prepared every op up to n, so
  # only the largest op-number of each backup is kept.
  defp record_prepare_ok(replica, prepare_ok) do
    acked = max(Map.get(replica.prepare_oks, prepare_ok.replica, 0), prepare_ok.op_number)
    %{replica | prepare_oks: Map.put(replica.prepare_oks, prepare_ok.replica, acked)}
  end

  # §5.4: op n is committed once f different backups have prepared it, besides
  # the primary. The primary then executes up to it, and sends COMMIT (§5.6).
  defp commit_prepared(replica) do
    f = div(replica.cluster_size - 1, 2)
    prepared = prepared_by(replica, f)

    if prepared > replica.commit_number do
      Telemetry.execute(
        [:replication, :quorum_reached],
        replica,
        %{count: 1, ack_count: f + 1, required: f + 1},
        %{extra_op_number: prepared}
      )

      committed = apply_committed_operations(replica, prepared)

      Telemetry.execute(
        [:protocol, :commit, :sent],
        committed,
        %{count: MapSet.size(committed.replicas)},
        %{extra_commit_number: prepared}
      )

      broadcast(committed, %Commit{view: committed.view_number, commit_number: prepared})
    else
      replica
    end
  end

  # The largest op-number that f different backups have all prepared.
  defp prepared_by(replica, 0), do: replica.op_number

  defp prepared_by(replica, f) do
    case replica.prepare_oks |> Map.values() |> Enum.sort(:desc) |> Enum.drop(f - 1) do
      [op_number | _] -> min(op_number, replica.op_number)
      [] -> 0
    end
  end

  # §5.5
  defp commit_impl(%Commit{} = commit, replica) do
    Telemetry.execute(
      [:protocol, :commit, :received],
      replica,
      %{count: 1},
      %{received_commit_number: commit.commit_number}
    )

    case normal_message_view(commit.view, replica) do
      :drop ->
        replica

      :later ->
        start_state_transfer(replica, commit.view, primary_for_view(commit.view, replica))

      :current ->
        # COMMIT is the primary's heartbeat (§5.6).
        Telemetry.execute(
          [:timer, :heartbeat_received],
          replica,
          %{count: 1},
          %{heartbeat_view: commit.view}
        )

        heard = reset_primary_inactivity_timer(replica)

        if primary?(heard),
          do: heard,
          else: apply_commit_number(heard, commit.commit_number)
    end
  end

  # §5.6: an idle primary sends COMMIT, which is also the heartbeat.
  defp heartbeat_tick_impl(replica) do
    if normal_primary?(replica) do
      Telemetry.execute(
        [:timer, :heartbeat_sent],
        replica,
        %{count: MapSet.size(replica.replicas)},
        %{}
      )

      replica
      |> broadcast(%Commit{view: replica.view_number, commit_number: replica.commit_number})
      |> emit(:restart_heartbeat_timer)
    else
      replica
    end
  end

  # §5.5: execute the operations up to k. A backup never advances its
  # commit-number past an entry it does not have: it asks for the missing
  # requests instead (§7, case 1).
  defp apply_commit_number(replica, commit_number) do
    cond do
      commit_number <= replica.commit_number -> replica
      commit_number > replica.op_number -> request_missing_operations(replica)
      commit_number <= replica.op_number -> apply_committed_operations(replica, commit_number)
    end
  end

  # Executes the operations up to `new_commit_number` (§5.4, §5.5), recording
  # each result in the client table. Only the primary replies to clients,
  # and the new commit-number is durable before it does (§8).
  defp apply_committed_operations(replica, new_commit_number, reply? \\ true)

  defp apply_committed_operations(replica, new_commit_number, _reply?)
       when new_commit_number <= replica.commit_number,
       do: replica

  defp apply_committed_operations(replica, new_commit_number, reply?) do
    entries = log_entries_range(replica.log, replica.commit_number + 1, new_commit_number)
    {executed, inner} = Enum.map_reduce(entries, replica.inner, &execute(replica, &1, &2))

    Telemetry.execute(
      [:state, :commit_advance],
      replica,
      %{operations_committed: new_commit_number - replica.commit_number},
      %{old_commit_number: replica.commit_number, new_commit_number: new_commit_number}
    )

    client_table =
      Enum.reduce(executed, replica.client_table, fn {entry, result}, table ->
        record_result(table, entry, result)
      end)

    committed = %{
      replica
      | commit_number: new_commit_number,
        inner: inner,
        client_table: client_table
    }

    if reply? and primary?(replica),
      do: committed |> emit_persist() |> emit_replies(executed),
      else: committed
  end

  defp execute(replica, entry, inner) do
    {new_inner, result} =
      Telemetry.span(
        [:state_machine, :operation],
        replica,
        %{extra_op_number: entry.op_number, operation: inspect(entry.operation)},
        fn -> replica.module.handle_commit(entry.operation, inner) end
      )

    {{entry, result}, new_inner}
  end

  defp emit_replies(replica, executed) do
    Enum.reduce(executed, replica, fn {entry, result}, acc ->
      emit_reply(acc, entry.client_id, entry.request_number, result)
    end)
  end

  # REPLY `v, s, x` to the client (§5.4), which the client id addresses.
  defp emit_reply(replica, client_id, request_number, result) do
    emit(
      replica,
      {:reply, client_id,
       %Reply{view: replica.view_number, request_number: request_number, result: result}}
    )
  end

  # §5.4 step 3, §5.5 step 3: the result of an executed request goes into the
  # client table, unless the client has a later request recorded.
  defp record_result(table, entry, result) do
    case Map.fetch(table, entry.client_id) do
      {:ok, {recorded, _}} when recorded > entry.request_number ->
        table

      {:ok, {_recorded, _}} ->
        Map.put(table, entry.client_id, {entry.request_number, {:executed, result}})

      :error ->
        Map.put(table, entry.client_id, {entry.request_number, {:executed, result}})
    end
  end

  # §5.2, §5.3: a request appended to the log is the latest of its client.
  defp record_request(table, entry) do
    case Map.fetch(table, entry.client_id) do
      {:ok, {recorded, _}} when recorded >= entry.request_number ->
        table

      {:ok, {_recorded, _}} ->
        Map.put(table, entry.client_id, {entry.request_number, :pending})

      :error ->
        Map.put(table, entry.client_id, {entry.request_number, :pending})
    end
  end

  # §6.5: after a new log is installed, the client table keeps the results of
  # executed requests, which every later log holds too, and records, for each
  # client, the latest request in the log. A request whose result the table no
  # longer holds is recorded as not executed, so a re-sent copy is dropped.
  defp rebuild_client_table(replica) do
    executed =
      replica.client_table
      |> Map.to_list()
      |> Enum.filter(fn {_client_id, {_request_number, result}} -> result != :pending end)
      |> Map.new()

    client_table = Enum.reduce(replica.log, executed, &record_request(&2, &1))

    %{replica | client_table: client_table}
  end

  # §5.3 step 3, §6.4: PREPARE-OK for the replica's op-number, to the primary.
  # A primary has nothing to acknowledge to itself.
  defp send_prepare_ok(replica) do
    if primary?(replica) do
      replica
    else
      primary_node = primary(replica)

      Telemetry.execute(
        [:protocol, :prepare_ok, :sent],
        replica,
        %{count: 1},
        %{extra_op_number: replica.op_number, to: primary_node}
      )

      send_to(replica, primary_node, %PrepareOk{
        view: replica.view_number,
        op_number: replica.op_number,
        replica: replica.node_id
      })
    end
  end

  # Section 4: State transfer (§7)

  # §7 case 1: the requests after op_number, from the primary.
  defp request_missing_operations(replica),
    do: send_get_state(replica, replica.op_number, primary(replica))

  # §5.1, §7 case 2 (correction): a replica that hears of a later view moves
  # to it in status view-change, keeping its log until the NEW-STATE arrives,
  # and asks for the requests after its commit_number.
  defp start_state_transfer(replica, view, target) do
    Telemetry.execute(
      [:state, :status_change],
      replica,
      %{count: 1},
      %{old_status: replica.status, new_status: :view_change}
    )

    entered = enter_view(replica, view)
    send_get_state(entered, entered.commit_number, target)
  end

  # GET-STATE goes to one of the other replicas (§7).
  defp send_get_state(%{node_id: node_id} = replica, _op_number, node_id), do: replica

  defp send_get_state(replica, op_number, target) do
    Telemetry.execute([:state_transfer, :request_sent], replica, %{count: 1}, %{to: target})

    send_to(replica, target, %GetState{
      view: replica.view_number,
      op_number: op_number,
      sender: replica.node_id
    })
  end

  # §7: only a normal replica in the requester's view answers, with its log
  # after the requester's op-number.
  defp get_state_impl(%GetState{} = get_state, replica) do
    Telemetry.execute(
      [:state_transfer, :request_received],
      replica,
      %{count: 1},
      %{from: get_state.sender}
    )

    if replica.status == :normal and get_state.view == replica.view_number and
         get_state.sender != replica.node_id and get_state.op_number <= replica.op_number do
      entries = log_entries_from(replica.log, get_state.op_number + 1)

      Telemetry.execute(
        [:state_transfer, :snapshot_sent],
        replica,
        %{count: 1, entries_count: length(entries)},
        %{to: get_state.sender}
      )

      send_to(replica, get_state.sender, %NewState{
        view: replica.view_number,
        log: entries,
        op_number: replica.op_number,
        commit_number: replica.commit_number,
        leader_id: replica.node_id
      })
    else
      replica
    end
  end

  # §7: install a NEW-STATE for the current view. In case 1 the replica is
  # normal and asked for the requests after its op-number; in case 2 it is
  # waiting in view-change after a later view and asked for those after its
  # commit-number.
  defp new_state_impl(%NewState{} = new_state, replica) do
    Telemetry.execute(
      [:state_transfer, :snapshot_received],
      replica,
      %{count: 1, entries_count: length(new_state.log)},
      %{from: new_state.leader_id}
    )

    after_op = new_state.op_number - length(new_state.log)

    cond do
      new_state.view != replica.view_number or after_op < 0 ->
        replica

      replica.status == :normal and after_op == replica.op_number ->
        install_new_state(replica, new_state, replica.log)

      replica.status == :view_change and after_op == replica.commit_number ->
        install_new_state(replica, new_state, Enum.take(replica.log, replica.commit_number))

      :otherwise ->
        replica
    end
  end

  # §7: the log becomes `prefix ++ l`, the replica is normal in its view, and
  # it executes up to k. (correction) It then acknowledges its new op-number.
  defp install_new_state(replica, new_state, prefix) do
    %{
      replica
      | op_number: new_state.op_number,
        status: :normal,
        last_normal_view: replica.view_number
    }
    |> replace_log(prefix ++ new_state.log)
    |> rebuild_client_table()
    |> apply_commit_number(new_state.commit_number)
    |> reset_primary_inactivity_timer()
    |> send_prepare_ok()
  end

  # Section 5: View changes (§6)

  # §6.1, §6.2: a START-VIEW-CHANGE for a later view starts a view change; one
  # for the current view, while in view-change, is counted.
  defp start_view_change_impl(%StartViewChange{} = start_view_change, replica) do
    cond do
      start_view_change.view > replica.view_number ->
        replica
        |> start_view_change(start_view_change.view)
        |> count_start_view_change(start_view_change.replica)

      start_view_change.view == replica.view_number and replica.status == :view_change ->
        count_start_view_change(replica, start_view_change.replica)

      :otherwise ->
        replica
    end
  end

  # §6.1: the primary-inactivity timer expired. The normal primary does not
  # time out on itself; any other replica moves on to the next view, and so
  # does a view change that stalls (§6.6).
  defp primary_inactivity_timeout_impl(replica) do
    if normal_primary?(replica) do
      replica
    else
      Telemetry.execute([:timer, :primary_timeout], replica, %{count: 1}, %{})
      start_view_change(replica, replica.view_number + 1)
    end
  end

  # §6.1: move to view `view` in status view-change and send START-VIEW-CHANGE
  # to the other replicas.
  defp start_view_change(replica, view) do
    Telemetry.execute(
      [:view_change, :start],
      replica,
      %{count: 1},
      %{old_view: replica.view_number, new_view: view, old_status: replica.status}
    )

    Telemetry.execute(
      [:state, :status_change],
      replica,
      %{count: 1},
      %{old_status: replica.status, new_status: :view_change}
    )

    entered = enter_view(replica, view)

    entered
    |> broadcast(%StartViewChange{view: view, replica: entered.node_id})
    |> maybe_send_do_view_change()
  end

  # Moves to a later view in status view-change (§6.1, §7 case 2), with the
  # bookkeeping of the new view empty. `last_normal_view` is the view just
  # left only if the replica was normal in it.
  defp enter_view(replica, view) do
    last_normal_view =
      if replica.status == :normal, do: replica.view_number, else: replica.last_normal_view

    reset_primary_inactivity_timer(%{
      replica
      | view_number: view,
        status: :view_change,
        last_normal_view: last_normal_view,
        prepare_oks: %{},
        start_view_changes: [],
        do_view_changes: %{},
        do_view_change_sent: false
    })
  end

  # §6.2: START-VIEW-CHANGEs for the current view, from replicas other than
  # this one, each counted once.
  defp count_start_view_change(replica, sender) do
    start_view_changes =
      if sender == replica.node_id or sender in replica.start_view_changes,
        do: replica.start_view_changes,
        else: [sender | replica.start_view_changes]

    Telemetry.execute(
      [:view_change, :vote_received],
      replica,
      %{vote_count: length(start_view_changes), required: div(replica.cluster_size - 1, 2)},
      %{from: sender}
    )

    maybe_send_do_view_change(%{replica | start_view_changes: start_view_changes})
  end

  # §6.2: once START-VIEW-CHANGEs for the current view have come from f other
  # replicas, send DO-VIEW-CHANGE to the primary of the view, once per view.
  defp maybe_send_do_view_change(replica) do
    if length(replica.start_view_changes) >= div(replica.cluster_size - 1, 2) and
         not replica.do_view_change_sent do
      new_primary = primary_for_view(replica.view_number, replica)

      Telemetry.execute(
        [:view_change, :do_view_change, :sent],
        replica,
        %{count: 1},
        %{to: new_primary}
      )

      # Durable before it is sent (§8): a restarted replica must not send a
      # second DO-VIEW-CHANGE for the view.
      send_to(%{replica | do_view_change_sent: true}, new_primary, %DoViewChange{
        view: replica.view_number,
        log: replica.log,
        last_normal_view: replica.last_normal_view,
        op_number: replica.op_number,
        commit_number: replica.commit_number,
        from: replica.node_id
      })
    else
      replica
    end
  end

  # §6.3, and §6.1 for a DO-VIEW-CHANGE of a later view.
  defp do_view_change_impl(%DoViewChange{} = do_view_change, replica) do
    Telemetry.execute(
      [:view_change, :do_view_change, :received],
      replica,
      %{count: 1},
      %{from: do_view_change.from}
    )

    current =
      if do_view_change.view > replica.view_number,
        do: start_view_change(replica, do_view_change.view),
        else: replica

    if do_view_change.view == current.view_number and current.status == :view_change and
         primary?(current) do
      # At most one DO-VIEW-CHANGE per sender.
      do_view_changes =
        Map.put_new(current.do_view_changes, do_view_change.from, do_view_change)

      maybe_start_view(%{current | do_view_changes: do_view_changes})
    else
      current
    end
  end

  # §6.3: with DO-VIEW-CHANGEs from f + 1 different replicas, its own among
  # them, the new primary takes the log with the largest last_normal_view,
  # then the largest op-number, executes up to the largest commit-number, and
  # sends START-VIEW.
  defp maybe_start_view(replica) do
    messages = Map.values(replica.do_view_changes)

    if length(messages) > div(replica.cluster_size - 1, 2) and
         Map.has_key?(replica.do_view_changes, replica.node_id) do
      best = best_do_view_change(messages)
      commit_number = Enum.reduce(messages, 0, &max(&1.commit_number, &2))

      Telemetry.execute(
        [:state, :status_change],
        replica,
        %{count: 1},
        %{old_status: replica.status, new_status: :normal}
      )

      started =
        %{
          replica
          | op_number: length(best.log),
            status: :normal,
            last_normal_view: replica.view_number,
            do_view_changes: %{},
            start_view_changes: []
        }
        |> replace_log(best.log)
        |> rebuild_client_table()
        |> apply_committed_operations(commit_number)

      started
      |> broadcast(%StartView{
        view: started.view_number,
        log: started.log,
        op_number: started.op_number,
        commit_number: started.commit_number
      })
      |> reset_primary_inactivity_timer()
      |> emit(:restart_heartbeat_timer)
    else
      replica
    end
  end

  # The first DO-VIEW-CHANGE with the largest last_normal_view, then the
  # largest op-number (§6.3).
  defp best_do_view_change([first | rest]) do
    Enum.reduce(rest, first, fn message, best ->
      if log_rank(message) > log_rank(best), do: message, else: best
    end)
  end

  defp log_rank(message), do: {message.last_normal_view, length(message.log)}

  # §6.4: accepted only from another replica, for a later view, or for the
  # current one while still in view-change.
  defp start_view_impl(%StartView{} = start_view, replica) do
    if primary_for_view(start_view.view, replica) != replica.node_id and
         (start_view.view > replica.view_number or
            (start_view.view == replica.view_number and replica.status == :view_change)) do
      Telemetry.execute(
        [:view_change, :complete],
        replica,
        %{count: 1},
        %{old_view: replica.view_number, new_view: start_view.view, old_status: replica.status}
      )

      Telemetry.execute(
        [:state, :view_change],
        replica,
        %{count: 1},
        %{old_view: replica.view_number, new_view: start_view.view}
      )

      Telemetry.execute(
        [:state, :status_change],
        replica,
        %{count: 1},
        %{old_status: replica.status, new_status: :normal}
      )

      # commit_number is left for apply_committed_operations to advance: it
      # never moves backwards (M2).
      started =
        %{
          replica
          | view_number: start_view.view,
            status: :normal,
            last_normal_view: start_view.view,
            op_number: length(start_view.log),
            prepare_oks: %{},
            start_view_changes: [],
            do_view_changes: %{}
        }
        |> replace_log(start_view.log)
        |> rebuild_client_table()
        |> apply_committed_operations(start_view.commit_number)
        |> reset_primary_inactivity_timer()

      # Acknowledge the uncommitted suffix: one PREPARE-OK for the op-number
      # covers every earlier operation (§5.4).
      if started.commit_number < started.op_number,
        do: send_prepare_ok(started),
        else: started
    else
      replica
    end
  end

  # Section 6: Private helpers

  defp configure_cluster(replica, nil), do: replica

  defp configure_cluster(replica, {node_id, replicas, cluster_size}),
    do: configure(replica, node_id, replicas, cluster_size)

  defp primary_for_view(view_number, replica),
    do: Configuration.primary([replica.node_id | MapSet.to_list(replica.replicas)], view_number)

  defp primary(%{status: :uninitialized}), do: nil
  defp primary(replica), do: primary_for_view(replica.view_number, replica)

  # Appends the next entry: op_number := n, and the request is the latest of
  # its client (§5.2, §5.3).
  defp append_log_entry(replica, entry) do
    Telemetry.execute(
      [:replication, :log_append],
      replica,
      %{count: 1, log_length: entry.op_number},
      %{extra_op_number: entry.op_number}
    )

    %{
      replica
      | log: replica.log ++ [entry],
        op_number: entry.op_number,
        client_table: record_request(replica.client_table, entry),
        log_write: pending_append(replica.log_write, entry)
    }
  end

  defp replace_log(replica, entries),
    do: %{replica | log: entries, log_write: {:replace, entries}}

  # The log's change since the last write to disk, as one write: an append to
  # it, or a replacement of all of it.
  defp pending_append(nil, entry), do: {:append, [entry]}
  defp pending_append({:append, entries}, entry), do: {:append, entries ++ [entry]}
  defp pending_append({:replace, entries}, entry), do: {:replace, entries ++ [entry]}

  defp log_entries_from(log, op_number), do: Enum.filter(log, &(&1.op_number >= op_number))

  # The log holds its entries in op-number order, so filtering keeps them in
  # the order they execute.
  defp log_entries_range(log, start_op, end_op),
    do: Enum.filter(log, &(&1.op_number >= start_op and &1.op_number <= end_op))

  # A normal primary sends heartbeats and does not time out on itself; every
  # other replica runs the primary-inactivity timer (§5.6, §6.1, §6.6).
  defp reset_primary_inactivity_timer(replica) do
    if normal_primary?(replica),
      do: emit(replica, :stop_primary_inactivity_timer),
      else: emit(replica, :restart_primary_inactivity_timer)
  end

  defp broadcast(replica, message) do
    replica.replicas
    |> MapSet.to_list()
    |> Enum.reduce(emit_persist(replica), &emit(&2, {:send, &1, message}))
  end

  # SPECIFICATION.md §8 (correction): the state is durable before any message leaves.
  defp send_to(replica, node_id, message),
    do: replica |> emit_persist() |> emit({:send, node_id, message})

  # SPECIFICATION.md §8 (correction): the durable state and the log reach the
  # disk together, so that a restart finds them as one step left them.
  defp emit_persist(replica),
    do: emit(%{replica | log_write: nil}, {:persist, durable_state(replica), replica.log_write})

  defp emit(replica, effect), do: %{replica | effects: [effect | replica.effects]}
end
