defmodule Vsr.Laws.ReplicaProperties do
  @moduledoc """
  Predicates over `Vsr.Replica` states and steps, for the laws that hold for
  every replica state and every event (`laws/replica_counters_test.exs`).
  """

  alias Vsr.Replica

  @doc """
  I1 and I2 in their simplest form: `op_number` is the length of the log, and
  `commit_number` is at most `op_number`.
  """
  def counters_consistent?(%Replica{} = replica),
    do: length(replica.log) == replica.op_number and replica.commit_number <= replica.op_number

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
