defmodule Vsr.Laws.Refinement do
  @moduledoc """
  The refinement check of the laws: every step a `VsrServer` replica takes is
  a sequence of steps of the Lean model `Vrr` (`lean/Vrr/Model.lean`), the
  model whose safety and liveness are proved there.

  ## Abstraction

  `abstract/1` maps a server state to a `Vrr.ProcState`, and `message/2` maps
  a VSR message to a `Vrr.Msg`:

    * A log entry is the command `{client_id, request_id, operation}`. The
      model's commands are opaque values compared for equality, and the
      model's primary only appends a command not already in its log, which
      stands in for the client table (`Vrr/Model.lean`, "Scope").
    * `op_number` is not part of the model state: it is the length of the
      log (I1), which `Vsr.Laws.Properties.well_formed?/1` checks.
    * `dvcSent` is the model's flag that DO-VIEW-CHANGE went out in the
      current view. While `normal` no step reads it and every step that
      leaves `normal` resets it, so both sides compare it only while in
      view change.
    * Replicas are named by their node ids rather than numbered; `primary/2`
      is `configuration[v mod n]` over the sorted ids, as in the server.
    * Messages the model does not have map to `:unmodelled`. Sending one is
      a stutter of the model; receiving one enables no step, so any change of
      state it causes fails the check.

  ## The check

  `refines?/1` takes what one callback of the server did: the abstract state
  before and after, the messages it sent, and the messages known to be in the
  network. It holds when some sequence of at most four model steps of this
  replica leads from the state before to the state after, such that every
  message sent was emitted by one of those steps or is known to be in the
  network already: sending it again adds nothing to the model's network,
  which is the set of messages ever sent. A message a step emits that the
  replica does not send is one the network lost, as when a group of one
  replica has no one to send PREPARE to.

  The model takes messages from the whole network. The check only lets a
  step use the message the replica is handling, the messages earlier steps
  of the same callback emitted, and what the replica remembers of the
  messages it received before (`learn/2`). That is a subset of the network,
  and every guard of the model only gets weaker as the network grows, so a
  step the check accepts is a model step. A message a replica receives was
  sent by another replica whose own steps are checked the same way, so
  together the replicas' steps are a run of `Vrr`.

  ## What a replica remembers

  Earlier messages enable only three kinds of step: commitOps counts
  PREPARE-OKs, sendDoViewChange counts START-VIEW-CHANGEs, and startView
  chooses among DO-VIEW-CHANGEs. So only those are remembered, for the
  current view and later ones, and in a form that does not depend on the
  order they arrived in, so that runs that differ only in that order reach
  the same state. Of the PREPARE-OKs of one replica in one view only the
  largest op-number is kept: a PREPARE-OK covers every earlier op.
  """

  alias Vsr.Message.Commit
  alias Vsr.Message.DoViewChange
  alias Vsr.Message.GetState
  alias Vsr.Message.NewState
  alias Vsr.Message.Prepare
  alias Vsr.Message.PrepareOk
  alias Vsr.Message.StartView
  alias Vsr.Message.StartViewChange

  # Lynx shows recursion terminates when a list shrinks, so the bound is a list.
  @max_steps [1, 2, 3, 4]

  ## Abstraction

  @doc "The configuration of a replica: its id and the sorted ids of the group."
  def config(vsr) do
    nodes = Enum.sort([vsr.node_id | MapSet.to_list(vsr.replicas)])
    %{self: vsr.node_id, nodes: nodes, f: div(length(nodes) - 1, 2)}
  end

  @doc "The `Vrr.ProcState` of a server state."
  def abstract(vsr) do
    status = abstract_status(vsr.status)

    %{
      view: vsr.view_number,
      status: status,
      log: abstract_log(vsr.log),
      commit: vsr.commit_number,
      lnv: vsr.last_normal_view,
      dvc_sent: status == :view_change and vsr.do_view_change_sent
    }
  end

  defp abstract_status(:normal), do: :normal
  defp abstract_status(:view_change), do: :view_change

  @doc "The model's log: the commands of the entries, which must be numbered `1..n`."
  def abstract_log(entries), do: abstract_entries(entries, 1)

  defp abstract_entries([], _next), do: []

  defp abstract_entries([%{op_number: next} = entry | rest], next),
    do: [command(entry.operation, entry.sender_id) | abstract_entries(rest, next + 1)]

  defp abstract_entries(_entries, _next), do: [:misnumbered]

  defp command(operation, %{client_id: client_id, request_id: request_id}),
    do: {client_id, request_id, operation}

  @doc """
  The `Vrr.Msg` of a message `to` a replica. NEW-STATE names its addressee in
  the model.
  """
  def message(%Prepare{} = m, _to),
    do: {:prepare, m.view, command(m.operation, m.from), m.op_number, m.commit_number}

  def message(%PrepareOk{} = m, _to), do: {:prepare_ok, m.view, m.op_number, m.replica}
  def message(%Commit{} = m, _to), do: {:commit, m.view, m.commit_number}
  def message(%StartViewChange{} = m, _to), do: {:svc, m.view, m.replica}

  def message(%DoViewChange{} = m, _to) do
    log = abstract_log(m.log)

    if length(log) == m.op_number,
      do: {:dvc, m.view, log, m.last_normal_view, m.commit_number, m.from},
      else: {:malformed, m}
  end

  def message(%StartView{} = m, _to) do
    log = abstract_log(m.log)

    if length(log) == m.op_number,
      do: {:start_view, m.view, log, m.commit_number},
      else: {:malformed, m}
  end

  def message(%GetState{} = m, _to), do: {:get_state, m.view, m.op_number, m.sender}

  def message(%NewState{} = m, to),
    do: {:new_state, m.view, commands(m.log), m.op_number, m.commit_number, to}

  def message(_other, _to), do: :unmodelled

  defp commands(entries), do: Enum.map(entries, &command(&1.operation, &1.sender_id))

  ## What a replica remembers

  @doc "Remembers a received message, if a later step may need it."
  def learn(known, {:prepare_ok, v, n, i}),
    do: :maps.put({:prepare_ok, v, i}, max(n, :maps.get({:prepare_ok, v, i}, known, 0)), known)

  def learn(known, {:svc, v, j}), do: :maps.put({:svc, v, j}, true, known)
  def learn(known, {:dvc, v, _, _, _, i} = m), do: :maps.put({:dvc, v, i}, m, known)
  def learn(known, _message), do: known

  @doc "Forgets what was remembered of views before `view`."
  def forget(known, view), do: :maps.filter(fn key, _ -> elem(key, 1) >= view end, known)

  @doc "The messages remembered."
  def messages(known) do
    known
    |> :maps.to_list()
    |> Enum.map(fn
      {{:prepare_ok, v, i}, n} -> {:prepare_ok, v, n, i}
      {{:svc, v, j}, true} -> {:svc, v, j}
      {{:dvc, _, _}, m} -> m
    end)
  end

  ## The check

  @doc """
  Whether a callback that took the replica from `pre` to `post`, sending
  `sent`, is a sequence of model steps, given the messages `known` to be in
  the network.
  """
  def refines?(%{config: config, pre: pre, post: post, sent: sent, known: known}) do
    sent = Enum.reject(sent, &(&1 == :unmodelled))
    search(config, pre, post, sent, known, [], @max_steps)
  end

  defp search(config, state, post, sent, known, emitted, steps) do
    (state == post and covered?(sent, emitted ++ known)) or
      search_step(config, state, post, sent, known, emitted, steps)
  end

  defp search_step(_config, _state, _post, _sent, _known, _emitted, []), do: false

  defp search_step(config, state, post, sent, known, emitted, [_ | steps]) do
    Enum.any?(successors(config, state, emitted ++ known, post), fn {next, out} ->
      search(config, next, post, sent, known, emitted ++ out, steps)
    end)
  end

  # Every message sent was emitted by a step, or was already in the network.
  defp covered?(sent, network), do: Enum.all?(sent, &member?(&1, network))

  defp member?(item, list), do: Enum.any?(list, &(&1 == item))

  ## Vrr.Step, one function per action of `lean/Vrr/Model.lean`

  defp successors(c, s, net, post) do
    client_request(c, s, post) ++
      send_commit(c, s) ++
      commit_ops(c, s, net) ++
      accept_prepare(c, s, net) ++
      accept_commit(c, s, net) ++
      timeout(c, s) ++
      higher_view_change(c, s, net) ++
      send_do_view_change(c, s, net) ++
      start_view(c, s, net) ++
      accept_start_view(c, s, net) ++
      later_view(c, s, net) ++
      request_state(s, c) ++
      answer_get_state(c, s, net) ++
      accept_new_state(c, s, net)
  end

  defp primary(c, view), do: hd(drop(c.nodes, rem(view, length(c.nodes))))
  defp primary?(c, s), do: primary(c, s.view) == c.self
  defp normal(s), do: %{s | dvc_sent: false}

  # §5.2. The model picks any command not in the log: the one that brings the
  # log closer to the state after is the only one worth trying.
  defp client_request(c, s, post) do
    with :normal <- s.status,
         true <- primary?(c, s),
         [cmd | _] <- drop(post.log, length(s.log)),
         false <- member?(cmd, s.log) do
      [{%{s | log: s.log ++ [cmd]}, [{:prepare, s.view, cmd, length(s.log) + 1, s.commit}]}]
    else
      _ -> []
    end
  end

  # §5.6
  defp send_commit(c, s) do
    if s.status == :normal and primary?(c, s),
      do: [{s, [{:commit, s.view, s.commit}]}],
      else: []
  end

  # §5.4
  defp commit_ops(c, s, net) do
    if s.status == :normal and primary?(c, s) do
      for k <- numbers(drop(s.log, s.commit), s.commit + 1),
          length(ackers(net, s.view, k, c.self)) >= c.f,
          do: {%{s | commit: k}, []}
    else
      []
    end
  end

  defp ackers(net, view, k, self) do
    net
    |> Enum.flat_map(fn
      {:prepare_ok, ^view, n, i} when k <= n and i != self -> [i]
      _ -> []
    end)
    |> distinct()
  end

  # §5.3
  defp accept_prepare(c, s, net) do
    if s.status == :normal and not primary?(c, s) do
      next = length(s.log) + 1
      view = s.view

      for {:prepare, ^view, cmd, ^next, k} <- net,
          do:
            {%{s | log: s.log ++ [cmd], commit: max(s.commit, k)},
             [{:prepare_ok, view, next, c.self}]}
    else
      []
    end
  end

  # §5.5
  defp accept_commit(c, s, net) do
    if s.status == :normal and not primary?(c, s) do
      view = s.view

      for {:commit, ^view, k} <- net,
          s.commit < k and k <= length(s.log),
          do: {%{s | commit: k}, []}
    else
      []
    end
  end

  # §6.1
  defp start_view_change(c, s, w) do
    if s.view < w do
      lnv = if s.status == :normal, do: s.view, else: s.lnv
      [{%{s | view: w, status: :view_change, lnv: lnv, dvc_sent: false}, [{:svc, w, c.self}]}]
    else
      []
    end
  end

  # §6.1, §6.6
  defp timeout(c, s) do
    if s.status == :normal and primary?(c, s),
      do: [],
      else: start_view_change(c, s, s.view + 1)
  end

  # §6.1, §6.2, §6.3
  defp higher_view_change(c, s, net) do
    net
    |> Enum.flat_map(fn
      {:svc, w, _} -> [w]
      {:dvc, w, _, _, _, _} -> [w]
      _ -> []
    end)
    |> distinct()
    |> Enum.flat_map(&start_view_change(c, s, &1))
  end

  # §6.2
  defp send_do_view_change(c, s, net) do
    view = s.view
    self = c.self

    others =
      net
      |> Enum.flat_map(fn
        {:svc, ^view, j} when j != self -> [j]
        _ -> []
      end)
      |> distinct()

    if s.status == :view_change and not s.dvc_sent and length(others) >= c.f,
      do: [{%{s | dvc_sent: true}, [{:dvc, view, s.log, s.lnv, s.commit, self}]}],
      else: []
  end

  # §6.3: any f + 1 DO-VIEW-CHANGEs from different replicas, its own among
  # them, and any of their logs with the largest last-normal view and then
  # the largest op-number.
  defp start_view(c, s, net) do
    view = s.view

    if s.status == :view_change and primary(c, view) == c.self do
      dvcs = distinct(for {:dvc, ^view, _, _, _, _} = m <- net, do: m)

      for quorum <- subsets(dvcs),
          senders = Enum.map(quorum, &elem(&1, 5)),
          distinct(senders) == senders,
          length(quorum) >= c.f + 1,
          member?(c.self, senders),
          {:dvc, _, log, lnv, _, _} <- quorum,
          Enum.all?(quorum, fn {:dvc, _, log2, lnv2, _, _} ->
            lnv2 < lnv or (lnv2 == lnv and length(log2) <= length(log))
          end) do
        k = quorum |> Enum.map(&elem(&1, 4)) |> Enum.reduce(0, &max/2)

        {normal(%{s | status: :normal, log: log, commit: k, lnv: view}),
         [{:start_view, view, log, k}]}
      end
    else
      []
    end
  end

  # §6.4
  defp accept_start_view(c, s, net) do
    for {:start_view, w, log, k} <- net,
        primary(c, w) != c.self,
        s.view < w or (s.view == w and s.status == :view_change) do
      out = if k < length(log), do: [{:prepare_ok, w, length(log), c.self}], else: []

      {normal(%{s | log: log, view: w, status: :normal, lnv: w, commit: max(s.commit, k)}), out}
    end
  end

  # §5.1, §7 case 2
  defp later_view(c, s, net) do
    if s.status == :normal do
      net
      |> Enum.flat_map(fn
        {:prepare, w, _, _, _} -> [w]
        {:prepare_ok, w, _, _} -> [w]
        {:commit, w, _} -> [w]
        _ -> []
      end)
      |> distinct()
      |> Enum.filter(&(&1 > s.view))
      |> Enum.map(fn w ->
        {%{s | view: w, status: :view_change, lnv: s.view, dvc_sent: false},
         [{:get_state, w, s.commit, c.self}]}
      end)
    else
      []
    end
  end

  # §7 case 1
  defp request_state(s, c) do
    if s.status == :normal,
      do: [{s, [{:get_state, s.view, length(s.log), c.self}]}],
      else: []
  end

  # §7
  defp answer_get_state(c, s, net) do
    if s.status == :normal do
      view = s.view

      for {:get_state, ^view, n1, i} <- net,
          i != c.self and n1 <= length(s.log),
          do: {s, [{:new_state, view, drop(s.log, n1), length(s.log), s.commit, i}]}
    else
      []
    end
  end

  # §7, with the correction that the replica acknowledges its new op-number.
  defp accept_new_state(c, s, net) do
    view = s.view
    self = c.self

    for {:new_state, ^view, l, n, k, ^self} <- net,
        length(l) <= n,
        next <- new_state_cases(s, l, n, k),
        do: {next, [{:prepare_ok, view, n, self}]}
  end

  defp new_state_cases(%{status: :normal} = s, l, n, k) do
    if n - length(l) == length(s.log),
      do: [%{s | log: s.log ++ l, commit: max(s.commit, k)}],
      else: []
  end

  defp new_state_cases(%{status: :view_change} = s, l, n, k) do
    if n - length(l) == s.commit,
      do: [
        normal(%{
          s
          | log: take(s.log, s.commit) ++ l,
            status: :normal,
            lnv: s.view,
            commit: max(s.commit, k)
        })
      ],
      else: []
  end

  ## Lists without hashing: the commands hold pids, which Lynx cannot order.

  defp distinct(list), do: distinct(list, [])
  defp distinct([], seen), do: Enum.reverse(seen)

  defp distinct([x | rest], seen),
    do: if(member?(x, seen), do: distinct(rest, seen), else: distinct(rest, [x | seen]))

  # Enum.take/2 and Enum.drop/2 reach code Lynx cannot show terminates.
  defp take(_list, 0), do: []
  defp take([], _count), do: []
  defp take([x | rest], count), do: [x | take(rest, count - 1)]

  defp drop(list, 0), do: list
  defp drop([], _count), do: []
  defp drop([_ | rest], count), do: drop(rest, count - 1)

  # The positions of a list's elements, counted from `first`.
  defp numbers([], _first), do: []
  defp numbers([_ | rest], first), do: [first | numbers(rest, first + 1)]

  defp subsets([]), do: [[]]

  defp subsets([x | rest]) do
    without = subsets(rest)
    Enum.map(without, &[x | &1]) ++ without
  end
end
