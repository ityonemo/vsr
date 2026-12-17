defmodule Vsr.Laws.Properties do
  @moduledoc """
  The correctness properties of `SPECIFICATION.md`, as predicates over
  `VsrServer` states, for use in Lynx laws.

  Each predicate names the property it states. They read the server's
  internal state directly: they are the specification's view of a replica, not
  part of its API.
  """

  alias Vsr.LawKv

  @doc """
  The structural invariants I1–I6 of SPECIFICATION.md §3.1, for one replica.
  """
  def well_formed?(replica),
    do: log_well_formed?(replica) and executed_prefix?(replica) and last_normal_view?(replica)

  @doc """
  I1 and I2 in their simplest form: `op_number` is the length of the log, and
  `commit_number` is at most `op_number`.
  """
  def counters_consistent?(replica),
    do: length(replica.log) == replica.op_number and replica.commit_number <= replica.op_number

  @doc """
  I1, I2, I4, I5: the log is numbered `1..op_number`, `commit_number` is at
  most `op_number`, and entry views are at most `view_number` and do not
  decrease along the log.
  """
  def log_well_formed?(replica) do
    log = replica.log

    log_numbered?(log, 1) and
      length(log) == replica.op_number and
      replica.commit_number <= replica.op_number and
      Enum.all?(log, &(&1.view <= replica.view_number)) and
      views_non_decreasing?(log)
  end

  @doc """
  I6: `last_normal_view` is at most `view_number`, and equals it while the
  replica is `normal`.
  """
  def last_normal_view?(replica) do
    replica.last_normal_view <= replica.view_number and
      (replica.status != :normal or replica.last_normal_view == replica.view_number)
  end

  # I1: entries are numbered 1..op_number, in order.
  defp log_numbered?([], _next), do: true
  defp log_numbered?([%{op_number: next} | rest], next), do: log_numbered?(rest, next + 1)
  defp log_numbered?(_log, _next), do: false

  # I5: entry views do not decrease along the log.
  defp views_non_decreasing?([first, second | rest]),
    do: first.view <= second.view and views_non_decreasing?([second | rest])

  defp views_non_decreasing?(_log), do: true

  @doc """
  I3: the service has executed exactly the committed prefix of the log, in
  order. The service state must equal replaying `log[1..commit_number]`
  through the sequential specification.
  """
  def executed_prefix?(replica) do
    {data, _results} = replay(committed(replica))
    replica.inner.data == data
  end

  @doc "The committed prefix `log[1..commit_number]`."
  def committed(replica), do: take(replica.log, replica.commit_number)

  @doc """
  Replays log entries through the sequential specification, returning the
  final data and each entry's operation and result, keyed by
  `{client_id, request_number}`.
  """
  def replay(entries) do
    Enum.reduce(entries, {%{}, %{}}, fn entry, {data, results} ->
      {data, result} = LawKv.apply_operation(data, entry.operation)
      {data, Map.put(results, request_key(entry), {entry.operation, result})}
    end)
  end

  defp request_key(entry), do: {entry.client_id, entry.request_number}

  @doc """
  S5 (at-most-once execution): no request `(client_id, request_number)` appears
  twice in the committed prefix.
  """
  def at_most_once?(replica) do
    keys = Enum.map(committed(replica), &request_key/1)
    length(keys) == length(Enum.uniq(keys))
  end

  @doc """
  S7 (linearizability), for a history ordered by one replica's committed log:
  every reply a client received is the result its request has at its position
  in that order, and the request there is the operation the client sent with
  that request number.
  """
  def replies_match?(replica, clients) do
    {_data, results} = replay(committed(replica))

    Enum.all?(clients, fn %{pid: client_id, state: client} ->
      Enum.all?(client.replies, fn {request_number, operation, reply} ->
        Map.fetch(results, {client_id, request_number}) == {:ok, {operation, reply}}
      end)
    end)
  end

  @doc """
  S7 (linearizability), for the history ordered by the longest committed
  prefix among the replicas. Under S1 that prefix extends every other one.
  """
  def replies_match_longest?(replicas, clients) do
    longest =
      Enum.reduce(replicas, hd(replicas), fn replica, longest ->
        if replica.state.commit_number > longest.state.commit_number,
          do: replica,
          else: longest
      end)

    replies_match?(longest.state, clients)
  end

  @doc """
  S1 (agreement): of any two replicas' committed prefixes, one is a prefix of
  the other.
  """
  def agreement?(replicas) do
    prefixes = Enum.map(replicas, &committed(&1.state))
    Enum.all?(prefixes, fn left -> Enum.all?(prefixes, &prefix_related?(left, &1)) end)
  end

  defp prefix_related?(left, right) do
    shorter = min(length(left), length(right))
    take(left, shorter) == take(right, shorter)
  end

  # The first `count` elements of a list.
  defp take(_list, 0), do: []
  defp take([], _count), do: []
  defp take([head | tail], count), do: [head | take(tail, count - 1)]
end
